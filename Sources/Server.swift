import Foundation
import Network
import CryptoKit
import Cocoa

let port:UInt16 = 18731
func httpsPort(_ dns:String, alternate:[String] = UserDefaults.standard.stringArray(forKey:"AlternateHTTPSHosts") ?? []) -> Int {
    alternate.contains(dns) ? 8444 : 8443
}
let pairingLifetime = 365 * 86400
let localHost = "127.0.0.1:\(port)"
func json(_ o:Object) -> Data { (try? JSONSerialization.data(withJSONObject:o)) ?? Data("{}".utf8) }
func token() -> String { (UUID().uuidString + UUID().uuidString).replacingOccurrences(of:"-",with:"") }
func digest(_ s:String) -> String { Data(SHA256.hash(data:Data(s.utf8))).base64EncodedString() }

// Access only on the relay queue. No prompt text or receipt is written to disk.
final class Receipt {
    let owner:String, id:String, folder:String, hash:String, cursor:Int64, old:Set<String>
    let imageCount:Int
    let created=Date()
    var step="Mac 已收到，正在打开对话"
    var entered=false
    var submittedAt:Date?
    var action="回车"
    var terminal:Object?
    var backgroundTarget:String?,clientID:String?,backgroundNote:String?
    init(owner:String,id:String,folder:String,text:String,cursor:Int64,chats:[Chat],imageCount:Int) {
        self.owner=owner;self.id=id;self.folder=folder;hash=digest(text)
        self.imageCount=imageCount;self.cursor=cursor;old=id=="new" ? Set(chats.map{$0.id}) : []
    }
    func check(_ history:History) -> Object {
        if let result=terminal {return result}
        if !entered {return ["phase":"sending","step":step]}
        do {
            let candidates=try backgroundTarget.map{[$0]} ?? (id=="new" ? history.chats().filter{!old.contains($0.id) && Destination.sameFolder($0.folder,folder)}.map{$0.id} : [id])
            let db=try history.reader()
            var matches=[Object]()
            for target in candidates {
                if let key=try history.matchingUser(db,target,after:cursor,hash:hash,imageCount:imageCount,clientID:clientID) {
                    matches.append(["phase":"confirmed","id":target,"key":key,"confirmed":true])
                }
            }
            if matches.count==1 {terminal=matches[0];return matches[0]}
        } catch {
            // A delayed or busy local history must never turn a posted Return into a rejection.
        }
        if let note=backgroundNote {return ["phase":"entered","confirmed":false,"step":note]}
        let delayed=(submittedAt?.timeIntervalSinceNow ?? 0) < -12
        let note=delayed ? "Mac 已请求发送（\(action)），尚未在对话中找到这条消息，请检查 Mac 草稿，勿重复发送。" : "Mac 已请求发送（\(action)） · 等待同步对话"
        return ["phase":"entered","confirmed":false,"step":note]
    }
}

final class Relay {
    let photoQueue=DispatchQueue(label:"Pocket.images")
    let queue = DispatchQueue(label:"Pocket.requests")
    var host = "", name = Host.current().localizedName ?? "Mac"
    var peers = [Object]()
    let history:History
    var backgroundAlerts=[String:String]()
    let web:URL
    let file:URL
    var code = "", expiry = Date.distantPast, attempts = 0
    var sessions = [String:Double]()
    var sending = false
    private var lastNonce=""
    private(set) var lastStatus="等待手机发送消息"
    var onStage:((String)->Void)?
    func updateStatus(_ nonce:String,_ stage:String) {
        guard nonce==lastNonce else {return}
        lastStatus=DateFormatter.localizedString(from:Date(),dateStyle:.none,timeStyle:.medium)+"  ·  "+stage
        onStage?(lastStatus)
    }
    func report(_ receipt:Receipt,_ nonce:String) -> Object {
        let result=receipt.check(history)
        if result["confirmed"] as? Bool == true && receipt.step != "已写入 Codex 对话" {
            receipt.step="已写入 Codex 对话"
            updateStatus(nonce,receipt.step)
        }
        return result
    }
    var listener: NWListener?
    var receipts = [String:Receipt]()
    var now:Double {Date().timeIntervalSince1970}
    init(_ web:URL,_ history:History, _ file:URL) {
        self.web=web;self.history=history;self.file=file
        if let data=try? Data(contentsOf:file), let old=try? JSONDecoder().decode([String:Double].self,from:data) {
            sessions=old.filter{$0.value>now}
        }
    }
    func save() throws {
        try FileManager.default.createDirectory(at:file.deletingLastPathComponent(),withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        try JSONEncoder().encode(sessions).write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
    func renew() -> String {
        code = String((0..<12).map{_ in "23456789ABCDEFGHJKLMNPQRSTUVWXYZ".randomElement()!})
        expiry = Date().addingTimeInterval(300); attempts=0
        return code
    }
    func revoke() throws {
        sessions=[:];code="";receipts.removeAll()
        if FileManager.default.fileExists(atPath:file.path) {try FileManager.default.removeItem(at:file)}
    }
    func start(_ state:@escaping (String?)->Void) throws {
        let params = NWParameters.tcp
        params.requiredLocalEndpoint = .hostPort(host:"127.0.0.1",port:NWEndpoint.Port(rawValue:port)!)
        let l = try NWListener(using:params)
        listener=l
        l.stateUpdateHandler = { s in
            switch s {
            case .ready: state(nil)
            case .failed(let e): state(e.localizedDescription)
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] c in
            guard let self=self else {c.cancel();return}
            c.start(queue:self.queue)
            self.queue.asyncAfter(deadline:.now()+45){c.cancel()}
            self.receive(c,Data())
        }
        l.start(queue:queue)
    }
    func receive(_ c:NWConnection,_ previous:Data) {
        c.receive(minimumIncompleteLength:1,maximumLength:65536){[weak self] chunk,_,end,error in
            guard let self=self,let chunk=chunk,error==nil else {c.cancel();return}
            var data=previous;data.append(chunk)
            do {
                guard data.count<=81920 else {throw Failure("请求过长",413)}
                if let split=data.range(of:Data("\r\n\r\n".utf8)) {
                    guard split.lowerBound<16384,let header=String(data:data[..<split.lowerBound],encoding:.utf8) else {throw Failure("请求无效")}
                    let lines=header.components(separatedBy:"\r\n")
                    let req=lines[0].split(separator:" ")
                    guard req.count==3, req[2]=="HTTP/1.1" else {throw Failure("请求无效")}
                    var h=[String:String]()
                    for line in lines.dropFirst() {
                        let kv=line.split(separator:":",maxSplits:1,omittingEmptySubsequences:false)
                        guard kv.count==2 else {throw Failure("请求无效")}
                        let k=kv[0].lowercased()
                        guard h[k]==nil || !["host","content-length","origin","cookie"].contains(k) else {throw Failure("请求无效")}
                        h[k]=kv[1].trimmingCharacters(in:.whitespaces)
                    }
                    guard h["transfer-encoding"]==nil, let n=Int(h["content-length"] ?? "0"),(0...8500000).contains(n) else {throw Failure("图片或文字过大",413)}
                    if n>65536 {
                        let key=h["host"]==localHost ? "pocketLocal":"__Host-pocket"
                        guard req[0]=="POST",req[1]=="/send",let credential=self.authCookie(h,key),
                              (self.sessions[digest(credential)] ?? 0)>self.now else {throw Failure("请先配对",401)}
                    }
                    let actual = data.count-split.upperBound
                    if actual==n {
                        try self.handle(c,String(req[0]),String(req[1]),h,Data(data[split.upperBound...]))
                        return
                    } else if actual>n {throw Failure("请求无效")}
                    guard !end else {throw Failure("请求不完整")}
                    let first=Data(data[split.upperBound...])
                    let method=String(req[0]),path=String(req[1])
                    c.receive(minimumIncompleteLength:n-actual,maximumLength:n-actual){rest,_,_,err in
                        guard let rest=rest,rest.count==n-actual,err==nil else {c.cancel();return}
                        do {try self.handle(c,method,path,h,first+rest)} catch {self.fail(c,error)}
                    }
                    return
                } else if data.count>16384 {throw Failure("请求头过长")}
                if end {c.cancel()} else { self.receive(c,data) }
            } catch {self.fail(c,error)}
        }
    }
    func framePolicy(_ path:String) -> String {
        // Only authenticated device lists offer these peers. The allowlist
        // is configured locally and intersected with same-owner Macs.
        let origins=peers.compactMap { peer -> String? in
            guard peer["panel"] as? Bool==true,let url=peer["url"] as? String,
                  url.range(of:"^https://[a-z0-9.-]+[.]ts[.]net:844[34]/$",options:.regularExpression) != nil else {return nil}
            return String(url.dropLast())
        }.sorted().joined(separator:" ")
        let allowed=origins.isEmpty ? "'none'" : origins
        return "frame-ancestors "+(path=="/panel" ? allowed : "'none'")+"; frame-src "+(path=="/" ? allowed : "'none'")
    }
    func reply(_ c:NWConnection,_ data:Data,_ status:Int=200,_ type:String="application/json",cookie:String="",page:String="") {
        let extra=cookie.isEmpty ? "" : "Set-Cookie: \(cookie)\r\n"
        let frames=page.isEmpty ? "frame-ancestors 'none'; frame-src 'none'" : framePolicy(page)
        let headers = "HTTP/1.1 \(status) \(status==200 ? "OK":"Error")\r\nContent-Type: \(type); charset=utf-8\r\nContent-Length: \(data.count)\r\nConnection: close\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nReferrer-Policy: no-referrer\r\nContent-Security-Policy: default-src 'self'; img-src 'self' data: blob:; \(frames); form-action 'none'; base-uri 'none'; object-src 'none'; style-src 'self' 'unsafe-inline'\r\n\(extra)\r\n"
        c.send(content:Data(headers.utf8)+data,completion:.contentProcessed{_ in c.cancel()})
    }
    func fail(_ c:NWConnection,_ e:Error) {
        let f=e as? Failure ?? Failure("Mac 端操作失败。请检查 Pocket。",500)
        reply(c,json(["error":f.message]),f.status)
    }
    func authCookie(_ h:[String:String],_ key:String) -> String? {
        let cookie=h["cookie"]?.components(separatedBy:";").map{$0.trimmingCharacters(in:.whitespaces)}.first{$0.hasPrefix(key+"=")}
        return cookie.map { String($0.dropFirst(key.count+1)) }
    }
    func handle(_ c:NWConnection,_ method:String,_ path:String,_ h:[String:String],_ body:Data) throws {
        guard let target=h["host"], target==localHost || (!host.isEmpty && target==host) else {throw Failure("地址无效",403)}
        let local=target==localHost
        let origin=(local ? "http://" : "https://")+target
        if method=="GET" {
            let files=["/":("index.html","text/html"),"/panel":("index.html","text/html"),"/app.js":("app.js","text/javascript"),"/app.css":("app.css","text/css")]
            guard let (file,type)=files[path] else {throw Failure("未找到",404)}
            reply(c,try Data(contentsOf:web.appendingPathComponent(file)),200,type,page:local ? "" : path);return
        }
        guard method=="POST", h["origin"]==origin,h["content-type"]=="application/json",h["x-pocket"]=="1",
              let input=try? JSONSerialization.jsonObject(with:body) as? Object else {throw Failure("请求来源无效",403)}
        let key=local ? "pocketLocal":"__Host-pocket"
        let credential=authCookie(h,key) ?? ""
        let secret=digest(credential)
        func setCookie(_ value:String,age:Int=pairingLifetime) -> String {
            "\(key)=\(value); Path=/; HttpOnly; SameSite=Strict; Max-Age=\(age)"+(local ? "":"; Secure")
        }
        if path=="/pair" {
            guard !code.isEmpty,expiry>Date(),attempts<8 else {throw Failure("配对码已失效，请在 Mac 上生成新码。",403)}
            attempts+=1
            guard let val=input["code"] as? String,val.uppercased()==code else {throw Failure("配对码有误",403)}
            let id=token()
            sessions=sessions.filter{$0.value>now}
            sessions[digest(id)]=now+Double(pairingLifetime)
            do {try save()} catch {sessions[digest(id)]=nil;throw error}
            code=""
            reply(c,json(["ok":true]),cookie:setCookie(id))
            return
        }
        guard credential.count==64, credential.utf8.allSatisfy({ (48...57).contains($0) || (65...70).contains($0) || (97...102).contains($0) }),
              let expires=sessions[secret],expires>now else {throw Failure("请先配对",401)}
        if path=="/logout" {
            sessions[secret]=nil
            do {try save()} catch {sessions[secret]=expires;throw error}
            reply(c,json(["ok":true]),cookie:setCookie("",age:0))
            return
        }
        let id=input["id"] as? String ?? ""
        let nonce=input["nonce"] as? String ?? ""
        if path=="/receipt" || path=="/send" {
            receipts=receipts.filter{$0.value.created.timeIntervalSinceNow > -1800}
            if let r=receipts[nonce],r.owner==secret {
                reply(c,json(report(r,nonce)));return
            }
            if path=="/receipt" {reply(c,json(["phase":"unknown"]));return}
        }
        let chats=try history.chats()
        if path=="/list" {
            // Old 30-day pairings migrate on first use. Don't rewrite the file on every poll.
            let age=Double(pairingLifetime)
            let renew=expires < now+age-86400
            if renew {
                sessions[secret]=now+age
                do {try save()} catch {sessions[secret]=expires;throw error}
            }
            let cookieHeader = renew || input["connect"] as? Bool == true
                ? setCookie(credential,age:max(1,Int((sessions[secret] ?? expires)-now))) : ""
            reply(c,json(["name":name,"peers":peers,"chats":chats.map{$0.object},"projects":history.projects(chats),
                          "hasRoutes":history.hasRoutes,"trusted":AXIsProcessTrusted(),"locked":locked(),"lockedSend":LocalCodex.enabled && LocalCodex.screenLocked,"sending":sending]),cookie:cookieHeader)
            return
        }
        let chat=chats.first{$0.id==id}
        guard chat != nil || (id=="new" && path=="/send") else {throw Failure("找不到对话",404)}
        if path=="/image" {
            guard let key=input["key"] as? String,let index=input["index"] as? Int else {throw Photo.missing}
            let large=input["large"] as? Bool==true
            photoQueue.async {
                let result=Result {try self.history.image(id,key:key,index:index,large:large)}
                self.queue.async {
                    guard (self.sessions[secret] ?? 0)>self.now else {self.fail(c,Failure("请先配对",401));return}
                    do {self.reply(c,json(try result.get()))} catch {self.fail(c,error)}
                }
            }
            return
        }
        if path=="/read" {
            let before=Int64(input["before"] as? String ?? "") ?? Int64.max
            var page=try history.page(id,before:before)
            if let alert=backgroundAlerts[id] {page["backgroundAlert"]=alert}
            reply(c,json(page));return
        }
        guard path=="/send",let raw=input["text"] as? String,
              UUID(uuidString:nonce) != nil else {throw Failure("请求无效")}
        guard history.hasRoutes else {throw Failure("请在 Mac 更新 ChatGPT 并打开一个 Codex 对话，再尝试发送。",409)}
        let text=normalized(raw),folder=input["folder"] as? String ?? ""
        guard !Desktop.isLegacyMarker(text) else {throw Failure("已拦截旧版定位文字，请用原指令发送。",409)}
        let photos=try Photo.uploads(input["photos"])
        guard !text.isEmpty || !photos.isEmpty,text.utf8.count<=24000,!text.contains("\0") else {throw Failure("请输入 1 至 24000 字节的文字。")}
        guard id != "new" || history.projects(chats).contains(folder) else {throw Failure("请选择有效项目。")}
        guard chat?.archived != true else {throw Failure("归档对话仅可查看。",409)}
        guard input["receipts"] as? Bool == true else {throw Failure("Pocket 已更新，请刷新网页后再发送。",409)}
        guard !sending,receipts[nonce]==nil else {throw Failure("正在发送或请求已处理，请刷新对话。",409)}
        let db=try history.reader()
        if id != "new",try history.status(db,id)=="inProgress" {throw Failure("此对话正在运行，请等回复结束再发送。",409)}
        let background=input["background"] as? Bool == true
        guard background==locked() else {throw Failure("Mac 锁屏状态已改变。请刷新后再发。",409)}
        if background && (!LocalCodex.enabled || !LocalCodex.screenLocked) {
            throw Failure("请在这台 Mac 的 Pocket 窗口开启锁屏发送。",409)
        }
        let cursor=try history.userCursor(db,id)
        let receipt=Receipt(owner:secret,id:id,folder:folder,text:text,cursor:cursor,chats:chats,imageCount:photos.count)
        if background {receipt.step="Mac 已收到，正在连接本机 Codex";receipt.clientID=nonce}
        backgroundAlerts[id]=nil
        receipts[nonce]=receipt
        lastNonce=nonce
        updateStatus(nonce,receipt.step)
        sending=true
        DispatchQueue.global(qos:.userInitiated).async {
            let update:(String)->Void={step in
                self.queue.async {
                    if step.contains("人工确认") || step.contains("连接已结束") {
                        self.backgroundAlerts[receipt.backgroundTarget ?? id]=step
                    }
                    if receipt.step != step {
                        receipt.step=step
                        self.updateStatus(nonce,step)
                    }
                }
            }
            let result=Result { () throws -> QueueResult? in
                if background {
                    return try LocalCodex.send(history:self.history,id:id,folder:chat?.folder ?? folder,
                        text:text,photos:photos,nonce:nonce,permitted:{
                            self.queue.sync {(self.sessions[secret] ?? 0)>self.now && self.receipts[nonce] === receipt}
                        },progress:update)
                }
                try Desktop.send(id,folder,text,photos,update)
                return nil
            }
            self.queue.async {
                self.sending=false
                switch result {
                case .success(let delivery):
                    receipt.entered=true
                    receipt.submittedAt=Date()
                    if let delivery=delivery {
                        receipt.backgroundTarget=delivery.thread
                        receipt.backgroundNote=delivery.message
                        self.updateStatus(nonce,delivery.message)
                    } else {
                        receipt.action=receipt.step.contains("点击发送") ? "点击发送" : "回车"
                        self.updateStatus(nonce,"已请求\(receipt.action)，等待历史记录")
                    }
                case .failure(let e):
                    let reason=(e as? Failure)?.message ?? (background ? "本机 Codex 后台不可用，未提交。请检查 ChatGPT 登录与版本。" : "未能在 Mac 上发送。")
                    self.updateStatus(nonce,reason)
                    receipt.terminal=["phase":"failed","error":reason]
                }
                self.reply(c,json(self.report(receipt,nonce)))
            }
        }
    }
}
