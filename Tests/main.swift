import Foundation
import Darwin

func check(_ ok: @autoclosure () throws -> Bool,_ note:String) throws {
    if try !ok() { fatalError(note) }
    print("PASS",note)
}
let dir=URL(fileURLWithPath:CommandLine.arguments[1])
let history=History(root:dir.path)
try check(httpsPort("mini.example",alternate:["mini.example"])==8444 && httpsPort("air.example",alternate:["mini.example"])==8443,"choose HTTPS port per device")
try check(history.hasRoutes && !History(root:dir.appendingPathComponent("missing").path).hasRoutes,"detect missing desktop routes")
let chats=try history.chats()
try check(chats.count==2,"filter out subagents")
let page=try history.page(chats[0].id,before:.max)
try check(page["more"] as? Bool==true,"has earlier messages")
let items=page["messages"] as! [Object]
try check(items.count==60 && items.first!["key"] as? String=="3","newest page")
let early=try history.page(chats[0].id,before:3)
try check((early["messages"] as! [Object]).count==2,"earlier page")
try check(try history.matchingUser(history.reader(),chats[0].id,after:60,hash:digest("问题 61"))=="61","reads user input")
try check(try history.status(history.reader(),chats[0].id)=="inProgress","busy chat")
try check(try history.matchingUser(history.reader(),chats[0].id,after:61,hash:digest("问题 61"))==nil,"ignore old duplicate text")
let folder="/tmp/项目 + & ?#"
let url=try Destination("new",folder).link()
let query=URLComponents(url:url,resolvingAgainstBaseURL:false)?.queryItems
try check(query?.count==1 && query?.first?.name=="path" && query?.first?.value==folder,"new chat URL only contains its path")
try check(try Destination(chats[0].id,"").link().absoluteString=="codex://threads/"+chats[0].id,"existing thread opens without prefill")
try check((try? Destination("invalid","/tmp").link())==nil,"reject invalid ID")
let marker="Pocket-"+UUID().uuidString
let existingTarget=Destination(chats[0].id,"")
let testBody="这是一条测试 + 1 & ? #\n第二行"
let draftURL=try existingTarget.draftLink(testBody)!
let parts=URLComponents(url:draftURL,resolvingAgainstBaseURL:false)!
try check(parts.scheme=="codex" && parts.host=="threads" && parts.path=="/"+chats[0].id,"prefill stays in exact local thread")
try check(parts.queryItems==[URLQueryItem(name:"prompt",value:testBody)] && !draftURL.absoluteString.contains("+"),"preserve Chinese, line breaks and reserved characters")
try check(try Destination("new",folder).draftLink(testBody)==nil,"no duplicate new thread via fallback")
try check(try existingTarget.draftLink(marker)==nil,"reject stale marker in fallback")
try check(try existingTarget.draftLink(String(repeating:"中",count:3000))==nil,"reject oversized prefill")
try check(!Desktop.canSubmit(expected:marker,actual:marker,withPhotos:false),"reject old marker even if exact")
try check(!Desktop.canSubmit(expected:"你好",actual:marker+"你好",withPhotos:false),"no Return on stale marker")
try check(!Desktop.canSubmit(expected:"你好",actual:"",withPhotos:false),"no Return on empty content")
try check(!Desktop.canSubmit(expected:"",actual:nil,withPhotos:true),"no Return for unreadable editor")
try check(Desktop.canSubmit(expected:"",actual:"",withPhotos:true),"confirmed image only")
try check(Desktop.canSubmit(expected:"你好",actual:"你好\n",withPhotos:false),"exact text")
try check(Desktop.sendLabel("发送") && Desktop.sendLabel("Send message") && Desktop.sendLabel("Send (Enter)"),"only known composer send labels")
try check(Desktop.sendLabel("发送消息（Enter）") && Desktop.sendLabel("Send (⌘Enter)") && !Desktop.sendLabel("发送指令到终端"),"accept shortcut suffix but not unrelated targets")
try check(!Desktop.sendLabel("发送反馈") && !Desktop.sendLabel("Resend") && !Desktop.sendLabel("Send to terminal") && !Desktop.sendLabel("允许"),"ignore unrelated and confirmation buttons")
try check(Desktop.matchesCopy("中文\n测试","中文\r\n测试",before:10,after:11),"fresh matching readback")
try check(!Desktop.matchesCopy("测试","测试",before:10,after:10) && !Desktop.matchesCopy("测试","别的草稿",before:10,after:11),"reject stale clipboard or wrong body")
try check(Desktop.sameDraft(chats[0].id,"测试","测试",false),"explicit matching text can reuse draft")
try check(!Desktop.sameDraft("new","测试","测试",false) && !Desktop.sameDraft(chats[0].id,"测试","测试",true) && !Desktop.sameDraft(chats[0].id,"测试","测试二",false),"protect new chats, attachments and unrelated drafts")
try check(Desktop.composerRank(role:"AXTextArea",classes:["ProseMirror"],label:"")==2,"recognized rich text composer")
try check(Desktop.composerRank(role:"AXTextField",classes:[],label:"Search")==0,"reject search field")
try check(Desktop.verifiedSelection(expected:"你好",body:nil,selected:"你好",full:false),"selection-only editor")
try check(!Desktop.verifiedSelection(expected:"你好",body:"草稿你好",selected:"你好",full:true),"protect other drafts")
try check(!Desktop.verifiedSelection(expected:"你好",body:"你好",selected:"你",full:false),"reject partial selection")
func route(_ sample:String,_ id:String,_ folder:String="") -> Bool {
    Destination(id,folder,root:dir.appendingPathComponent(sample).path).isCurrent
}
try check(route("existing",chats[0].id),"active account and thread")
try check(!route("mismatch",chats[0].id),"reject another foreground conversation")
try check(!route("signed-out",chats[0].id),"reject signed-out route")
try check(route("new","new",dir.path),"active new project")
try check(!route("new","new","/tmp"),"reject wrong project")
func prepared(_ mode:String,_ path:String) throws -> Destination {
    try Destination("new",path,root:dir.appendingPathComponent(mode).path).prepared()
}
var mini=try prepared("home-no-route",dir.path)
let opening=URLComponents(url:try mini.link(),resolvingAgainstBaseURL:false)?.queryItems
try check(opening==[URLQueryItem(name:"path",value:dir.path),URLQueryItem(name:"projectId",value:"p")],"open exact desktop project with path and ID")
try check(!mini.isCurrent && !route("home-no-route",chats[0].id),"missing route cannot authorize by itself")
mini.didOpenNewPage()
try check(mini.isCurrent,"confirmed new page with matching project and no saved route")
var wrong=try prepared("home-no-route",dir.appendingPathComponent("home-no-route").path)
wrong.didOpenNewPage()
try check(wrong.match == .wrongProject,"other actual project cannot be used for new thread")
for scenario in ["bad-route","ambiguous-project","existing"] {
    var invalid=try prepared(scenario,dir.path)
    invalid.didOpenNewPage()
    try check(!invalid.isCurrent,"reject new thread on "+scenario)
}
try check((try? prepared("signed-out",dir.path))==nil,"reject signed out before opening new chat")
try check((try? Photo.local("/etc/hosts"))==nil,"reject arbitrary file read")
try check((try? Photo.uploads(["not a photo"]))==nil,"reject bogus upload")
try check(Photo.clipboardFile(URL(fileURLWithPath:"/tmp/codex-clipboard-"+UUID().uuidString+".jpg")),"Codex temp image name")
if CommandLine.arguments.contains("--local") {
    let local=History()
    let existing=try local.chats()
    let matches=existing.filter{Destination($0.id,"").isCurrent}
    print("Current route matches",matches.count,"of",existing.count,"chats")
    let recent=try local.page(existing.first!.id,before:.max)
    print("Local read-only check:",existing.count,"chats,",(recent["messages"] as! [Object]).count,"visible recent messages")
    if let i=CommandLine.arguments.firstIndex(of:"--photo"),CommandLine.arguments.count>i+1 {
        let sample=try Photo.local(CommandLine.arguments[i+1])
        let (_,width,height)=try Photo.source(sample)
        print("Local attachment size",width,height)
    }
    exit(0)
}
let relay=Relay(URL(fileURLWithPath:FileManager.default.currentDirectoryPath+"/Web"),history,dir.appendingPathComponent("sessions"))
let waiting=Receipt(owner:"sample",id:chats[0].id,folder:"",text:"not submitted",cursor:61,chats:chats,imageCount:0)
waiting.entered=true
waiting.action="点击发送"
waiting.submittedAt=Date().addingTimeInterval(-13)
let unconfirmed=waiting.check(history)
try check(unconfirmed["phase"] as? String=="entered" && unconfirmed["confirmed"] as? Bool==false && (unconfirmed["step"] as? String)?.contains("点击发送")==true,"unconfirmed button press stays pending")
try check(LocalCodex.validBinding(digest("desktop|cli")) && !LocalCodex.validBinding(nil) &&
          !LocalCodex.validBinding(String(repeating:"a",count:64)), "stored binding matches actual app format")
// Verify the locked path never falls back to UI or starts a different item.
let lockedID=chats[0].id, requestID=UUID().uuidString
for scenario in ["ok","wrong-directory","other-thread","busy","pending","disconnected","denied","disabled","start-lost"] {
    var calls=[String]()
    do {
        let result=try LocalQueue.submit(id:lockedID,folder:dir.path,text:"test",photos:[],nonce:requestID,rpc:{ method,params in
            calls.append(method)
            precondition(params["threadId"] as? String==lockedID)
            if method=="thread/queue/list" {return ["data":scenario=="pending" ? [["id":"other"]] : []]}
            if method=="thread/resume" && scenario=="busy" {throw LocalCodex.Rejection.busy}
            if method=="thread/queue/add" {
                if scenario=="disconnected" {throw Failure("lost response")}
                if scenario=="denied" {throw LocalCodex.Rejection.other}
                return ["queuedSubmission":["id":"mine","clientUserMessageId":requestID]]
            }
            if method=="thread/queue/start" {
                precondition(params["queuedSubmissionId"] as? String=="mine")
                if scenario=="start-lost" {throw Failure("lost response")}
                return ["turn":["id":"turn-1"]]
            }
            return ["thread":["id":scenario=="other-thread" ? UUID().uuidString : lockedID,
                             "cwd":scenario=="wrong-directory" ? "/" : dir.path],
                    "cwd":dir.path,"sandbox":["type":"workspaceWrite"]]
        },allowed:{scenario != "disabled"},progress:{_ in})
        try check(["ok","busy","disconnected","start-lost"].contains(scenario) && (result.turn != nil)==(scenario=="ok"),"queue outcome "+scenario)
        try check(calls.filter{$0=="thread/queue/add"}.count==1 && calls.contains("thread/queue/start")==(["ok","start-lost"].contains(scenario)),"no duplicate "+scenario)
    } catch {
        try check(["wrong-directory","other-thread","pending","denied","disabled"].contains(scenario) && !calls.contains("thread/queue/start") && (scenario=="denied" || !calls.contains("thread/queue/add")),"blocked "+scenario)
    }
}
let peers:Object=[
    "mac":["OS":"macOS","UserID":1,"DNSName":"mini.tailtest.ts.net."],
    "other":["OS":"macOS","UserID":2,"DNSName":"other.tailtest.ts.net."],
    "extra":["OS":"macOS","UserID":1,"DNSName":"work.tailtest.ts.net."]]
let network=try NetworkInfo(["Self":["UserID":1,"DNSName":"air.tailtest.ts.net."],"BackendState":"Running","CertDomains":["test"],"Peer":peers],
    panelHosts:["mini.tailtest.ts.net:8443","other.tailtest.ts.net:8443"])
relay.peers=network.peers
try check(network.peers.count==2 && relay.framePolicy("/panel")=="frame-ancestors https://mini.tailtest.ts.net:8443; frame-src 'none'","only configured same-owner Macs can embed a panel")
try check(relay.framePolicy("/")=="frame-ancestors 'none'; frame-src https://mini.tailtest.ts.net:8443","home cannot be embedded")
let legacy=String(repeating:"D",count:64)
relay.sessions[digest(legacy)]=relay.now+29*86400
try relay.save()
let restored=Relay(relay.web,history,relay.file)
try check(restored.sessions[digest(legacy)] != nil,"load previous pairing from disk")
let isolated=Relay(relay.web,history,dir.appendingPathComponent("revoke-test"))
isolated.sessions=restored.sessions
try isolated.save()
try isolated.revoke()
try check(Relay(relay.web,history,isolated.file).sessions.isEmpty,"revocation persists across restart")
relay.name="Studio Mac"
relay.peers=[["name":"MacBook Air","url":"https://example.test/","online":true]]
relay.code="ABCDEFGHJKLM";relay.expiry=Date().addingTimeInterval(300)
try relay.start {error in
    if let e=error {fatalError(e)}
    print("ready")
    fflush(stdout)
}


func mockPaste(_ id:String,_ folder:String,_ text:String,_ photos:[Photo],_ progress:@escaping (String)->Void) throws {
    progress("正在核对输入框")
    guard dir.lastPathComponent=="fixture" else {throw Failure("Wrong fixture")}
    if text=="延迟入库" {return}
    if text=="发送进度测试" {Thread.sleep(forTimeInterval:3.5)}
    if text=="定位失败" {throw Failure("测试定位失败")}
    let p=Process()
    p.executableURL=URL(fileURLWithPath:"/usr/bin/env")
    p.arguments=["python3","Tests/event.py",dir.path,id,folder,text]
    if !photos.isEmpty {
        let file=dir.appendingPathComponent("mock-photos.json")
        try JSONEncoder().encode(photos.map{$0.png.base64EncodedString()}).write(to:file,options:.atomic)
        p.arguments?.append(file.path)
    }
    try p.run();p.waitUntilExit()
    if p.terminationStatus != 0 {throw Failure("Fixture failure")}
}

dispatchMain()
