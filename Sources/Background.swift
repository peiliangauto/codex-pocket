import Foundation
import Darwin
import CoreGraphics

// A private stdio child, never a network listener. All user input travels as
// JSON over the pipe. Do not pass prompts via shell arguments or URL schemes.
final class LocalCodex {
    static let binary = "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex"
    static let preference = "LockedSendBinding"
    static func validBinding(_ value:String?) -> Bool {
        guard let value=value,let data=Data(base64Encoded:value) else {return false}
        return data.count==32 && data.base64EncodedString()==value
    }
    static var enabled:Bool {validBinding(UserDefaults.standard.string(forKey:preference))}
    static var screenLocked:Bool {
        (CGSessionCopyCurrentDictionary() as? Object)?["CGSSessionScreenIsLocked"] as? Bool == true
    }
    static let unavailable = Failure("无法连接本机 Codex 后台，请检查 ChatGPT 版本和登录状态。",409)
    static let mismatch = Failure("后台账号或项目不匹配，未提交。请在 Mac 核对后重新开启锁屏发送。",409)
    private let task=Process(), input=Pipe(), output=Pipe()
    private var buffer=Data(), sequence=0
    private var deadline:DispatchWorkItem?
    private var done=Set<String>()
    private var started=[String:String]()
    var notice:((String)->Void)?
    init(home:String=NSHomeDirectory()) throws {
        task.executableURL=URL(fileURLWithPath:Self.binary)
        task.arguments=["app-server","--stdio"]
        task.currentDirectoryURL=URL(fileURLWithPath:home)
        var env=ProcessInfo.processInfo.environment
        env["CODEX_HOME"]=home+"/.codex"
        for key in ["OPENAI_API_KEY","CODEX_API_KEY","OPENAI_BASE_URL","CODEX_THREAD_ID"] {env.removeValue(forKey:key)}
        task.environment=env
        task.standardInput=input;task.standardOutput=output;task.standardError=FileHandle.nullDevice
        _=fcntl(input.fileHandleForWriting.fileDescriptor,F_SETNOSIGPIPE,1)
        try task.run()
        timeout(32)
        do {
            _=try call("initialize",["clientInfo":["name":"pocket_mac","version":"1.7.0"],"capabilities":["experimentalApi":true]])
            try write(["method":"initialized"])
        } catch {close();throw error}
    }
    private func timeout(_ seconds:Double) {
        deadline?.cancel()
        let item=DispatchWorkItem { [weak task] in if let task=task,task.isRunning {task.terminate()} }
        deadline=item
        DispatchQueue.global().asyncAfter(deadline:.now()+seconds,execute:item)
    }
    func close() {
        deadline?.cancel()
        try? input.fileHandleForWriting.close()
        let proc=task
        DispatchQueue.global().asyncAfter(deadline:.now()+3) {if proc.isRunning {proc.terminate()}}
    }
    deinit {close()}
    private func write(_ object:Object) throws {
        var bytes=try JSONSerialization.data(withJSONObject:object)
        bytes.append(10)
        try input.fileHandleForWriting.write(contentsOf:bytes)
    }
    private func read() throws -> Object {
        var offset=buffer.startIndex
        while true {
            if let end=buffer[offset...].firstIndex(of:10) {
                let line=buffer[..<end]
                buffer.removeSubrange(...end)
                guard let obj=try JSONSerialization.jsonObject(with:line) as? Object else {throw Self.unavailable}
                return obj
            }
            offset=buffer.endIndex
            guard buffer.count<64*1024*1024 else {throw Self.unavailable}
            var block=[UInt8](repeating:0,count:65536)
            let n=Darwin.read(output.fileHandleForReading.fileDescriptor,&block,65536)
            if n < 0 && errno == EINTR {continue}
            guard n>0 else {throw Self.unavailable}
            buffer.append(contentsOf:block.prefix(n))
        }
    }
    private func handle(_ event:Object) throws {
        if let rid=event["id"],event["method"] != nil {
            // A paired browser is never an approval authority.
            try write(["id":rid,"error":["code":-32601,"message":"Pocket cannot grant approvals or provide interactive input"]])
            notice?("后台操作需要人工确认，未自动批准。请解锁 Mac 后在原对话继续。")
        }
        if let params=event["params"] as? Object,let thread=params["threadId"] as? String,
           let turn=params["turn"] as? Object,let id=turn["id"] as? String {
            if event["method"] as? String=="turn/started" {started[thread]=id}
            if event["method"] as? String=="turn/completed" {done.insert(id)}
        }
    }
    enum Rejection:Error { case busy, other }
    func call(_ method:String,_ params:Object) throws -> Object {
        sequence+=1
        try write(["id":sequence,"method":method,"params":params])
        while true {
            let obj=try read()
            guard obj["method"] == nil,obj["id"] as? Int==sequence else {try handle(obj);continue}
            if let result=obj["result"] as? Object {return result}
            if let error=obj["error"] as? Object {
                if (error["message"] as? String)?.contains("already has an active writer")==true {throw Rejection.busy}
                throw Rejection.other
            }
            throw Self.unavailable
        }
    }
    func monitor(_ turn:String) {
        timeout(24*3600)
        DispatchQueue.global(qos:.utility).async { [self] in
            defer {close()}
            do {while !done.contains(turn) {try handle(read())}}
            catch {notice?("后台连接已结束，请在对话中核对进度。")}
        }
    }
    func binding(_ history:History) throws -> String {
        let who=try call("account/read",["refreshToken":false])
        guard let account=who["account"] as? Object,account["type"] as? String=="chatgpt",
              let uid=who["userId"] as? String,!uid.isEmpty else {throw Self.unavailable}
        let desktop=try Destination.Snapshot(history.root)
        return digest(desktop.owner+"|"+uid+"|"+((account["email"] as? String) ?? ""))
    }
    static func enable() throws {
        let client=try LocalCodex()
        let key=try client.binding(History())
        UserDefaults.standard.set(key,forKey:preference)
    }
    static func send(history:History,id:String,folder:String,text:String,photos:[Photo],nonce:String,
                     permitted:@escaping ()->Bool, progress:@escaping (String)->Void) throws -> QueueResult {
        let client=try LocalCodex()
        let key=try client.binding(history)
        let owner=try Destination.Snapshot(history.root).owner
        guard key==UserDefaults.standard.string(forKey:preference) else {throw mismatch}
        client.notice=progress
        let result=try LocalQueue.submit(id:id,folder:folder,text:text,photos:photos,nonce:nonce,
            rpc:client.call,allowed:{
                guard Self.screenLocked,UserDefaults.standard.string(forKey:preference)==key,permitted() else {return false}
                guard (try? Destination.Snapshot(history.root).owner)==owner,
                      let chats=try? history.chats() else {return false}
                if id=="new" {return history.projects(chats).contains(folder)}
                guard let chat=chats.first(where:{$0.id==id}),!chat.archived,
                      Destination.sameFolder(chat.folder,folder),
                      let status=try? history.status(history.reader(),id) else {return false}
                return status != "inProgress"
            },progress:progress)
        // Some desktop builds consume an item before queue/start responds.
        // Keep their worker alive too, but confirm only via clientId in history.
        if let turn=result.turn ?? client.started[result.thread] {
            client.monitor(turn)
            return QueueResult(thread:result.thread,turn:turn,message:"后台已启动 · 等待写入对话")
        }
        return result
    }
}

struct QueueResult {
    let thread:String
    let turn:String?
    let message:String
}

enum LocalQueue {
    typealias RPC=(String,Object)throws->Object
    static func submit(id:String,folder:String,text:String,photos:[Photo],nonce:String,
                       rpc:RPC,allowed:()->Bool,progress:(String)->Void) throws -> QueueResult {
        guard id=="new" || UUID(uuidString:id) != nil,UUID(uuidString:nonce) != nil,
              folder.hasPrefix("/"),allowed() else {throw LocalCodex.mismatch}
        var input=[Object]()
        if !text.isEmpty {input.append(["type":"text","text":text])}
        for photo in photos {input.append(["type":"image","url":"data:image/png;base64,"+photo.png.base64EncodedString()])}
        guard !input.isEmpty,photos.reduce(0,{$0+$1.png.count}) < 33*1024*1024 else {throw Photo.invalid}
        func checked(_ response:Object) throws -> String {
            guard let thread=response["thread"] as? Object,let actual=thread["id"] as? String,
                  UUID(uuidString:actual) != nil,id=="new" || id==actual,
                  let cwd=thread["cwd"] as? String,Destination.sameFolder(cwd,folder) else {throw LocalCodex.mismatch}
            return actual
        }
        func empty(_ target:String) throws {
            let list=try rpc("thread/queue/list",["threadId":target,"limit":1])
            guard let entries=list["data"] as? [Object],entries.isEmpty else {
                throw Failure("这个对话已有排队消息，请先核对原对话。",409)
            }
        }
        var isDir:ObjCBool=false
        guard FileManager.default.fileExists(atPath:folder,isDirectory:&isDir), isDir.boolValue else {
            throw Failure("项目目录不存在，请检查 Mac 上的文件夹。",409)
        }
        var owned=true, info:Object
        progress("正在核对后台项目与对话")
        if id=="new" {
            info=try rpc("thread/start",["cwd":folder,"threadSource":"vscode"])
        } else {
            let current=try rpc("thread/read",["threadId":id,"includeTurns":false])
            _=try checked(current)
            try empty(id)
            do {info=try rpc("thread/resume",["threadId":id,"excludeTurns":true])}
            catch LocalCodex.Rejection.busy {info=current;owned=false}
        }
        let target=try checked(info)
        if owned {
            if let thread=info["thread"] as? Object,let status=thread["status"] as? Object,
               status["type"] as? String=="active" {throw Failure("Codex 正在工作，请稍后再试。",409)}
            guard let root=info["cwd"] as? String,Destination.sameFolder(root,folder),
                  let sandbox=info["sandbox"] as? Object,let kind=sandbox["type"] as? String,
                  ["workspaceWrite","readOnly"].contains(kind) else {
                throw Failure("无法确认后台项目的受限权限，未提交。请解锁后在桌面继续。",409)
            }
        }
        try empty(target)
        guard allowed() else {throw Failure("锁屏状态、配对或对话已变化，未提交。请刷新。",409)}
        progress("正在提交到本机 Codex 队列")
        func waiting(_ msg:String)->QueueResult {QueueResult(thread:target,turn:nil,message:msg)}
        // From this point an interrupted response may still have reached Codex.
        // Never replay the command or fall back to a paste.
        let payload:Object=["threadId":target,"input":input,"clientUserMessageId":nonce]
        // The first turn on a brand-new thread may autostart when queued.
        // Send it once directly and retain the exact returned turn ID.
        if id=="new" {
            do {
                let response=try rpc("turn/start",payload)
                guard let turn=response["turn"] as? Object,let tid=turn["id"] as? String else {throw LocalCodex.unavailable}
                return QueueResult(thread:target,turn:tid,message:"后台已启动 · 等待写入对话")
            } catch is LocalCodex.Rejection {throw Failure("Codex 未能启动新对话。",409)}
            catch {return waiting("未核实后台回执，请核对新对话。")}
        }
        let response:Object
        do {response=try rpc("thread/queue/add",payload)}
        catch is LocalCodex.Rejection {throw Failure("本机 Codex 拒绝加入队列，请检查版本与对话状态。",409)}
        catch {return waiting("队列回执中断，请核对历史，勿重复发送。")}
        guard let item=response["queuedSubmission"] as? Object,item["clientUserMessageId"] as? String==nonce,
              let qid=item["id"] as? String,!qid.isEmpty else {return waiting("未核实队列回执，请核对原对话。")}
        guard owned else {return waiting("已排队 · 对话由桌面占用，等待桌面处理，可能需解锁。")}
        progress("已排队 · 正在启动任务")
        do {
            let result=try rpc("thread/queue/start",["threadId":target,"queuedSubmissionId":qid])
            guard let turn=result["turn"] as? Object,let tid=turn["id"] as? String else {throw LocalCodex.unavailable}
            return QueueResult(thread:target,turn:tid,message:"后台已启动 · 等待写入对话")
        } catch {return waiting("已排队，未确认启动。请核对原对话，勿重复发送。")}
    }
}
