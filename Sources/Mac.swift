import Cocoa
import CoreImage

func tailPath() -> String? {
    ["/opt/homebrew/bin/tailscale","/usr/local/bin/tailscale","/Applications/Tailscale.app/Contents/MacOS/Tailscale"].first{FileManager.default.isExecutableFile(atPath:$0)}
}
func readStatus(_ path:String,_ args:[String]) throws -> Object {
    let p=Process(),pipe=Pipe()
    p.executableURL=URL(fileURLWithPath:path);p.environment=ProcessInfo.processInfo.environment.merging(["TAILSCALE_BE_CLI":"1"]){_,new in new};p.arguments=args
    p.standardOutput=pipe;p.standardError=FileHandle.nullDevice
    try p.run()
    DispatchQueue.global().asyncAfter(deadline:.now()+10){ if p.isRunning { p.terminate() } }
    let data=pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus==0,let info=try? JSONSerialization.jsonObject(with:data) as? Object else {throw Failure("请先在 Mac 上启动并登录 Tailscale。")}
    return info
}
func serveConfigs(_ cfg:Object) -> [Object] {
    [cfg]+Array(((cfg["Foreground"] as? [String:Object]) ?? [:]).values)
}
func proxyReady(_ cfg:Object,_ host:String) -> Bool {
    serveConfigs(cfg).contains { part in
        guard let web=(part["Web"] as? Object)?[host] as? Object,
              let handlers=web["Handlers"] as? Object,let handler=handlers["/"] as? Object,
              let dest=handler["Proxy"] as? String else {return false}
        return dest=="http://"+localHost || dest=="http://"+localHost+"/"
    }
}
struct NetworkInfo {
    let host:String,peers:[Object]
    init(_ info:Object, panelHosts:[String] = UserDefaults.standard.stringArray(forKey:"PanelHosts") ?? []) throws {
        guard info["BackendState"] as? String=="Running",let me=info["Self"] as? Object,let user=me["UserID"] as? NSNumber else {throw Failure("请先连接 Tailscale。")}
        func address(_ data:Object) -> String? {
            guard let dns=(data["DNSName"] as? String)?.lowercased().trimmingCharacters(in:CharacterSet(charactersIn:".")),
                  dns.hasSuffix(".ts.net"),dns.range(of:"^[a-z0-9.-]+$",options:.regularExpression) != nil else {return nil}
            return dns + ":\(httpsPort(dns))"
        }
        guard let dns=address(me),!(info["CertDomains"] as? [String] ?? []).isEmpty else {throw Failure("请在 Tailscale 的 DNS 设置中开启 HTTPS Certificates。")}
        host=dns
        peers=((info["Peer"] as? [String:Object]) ?? [:]).values.compactMap { peer in
            guard peer["OS"] as? String=="macOS",peer["UserID"] as? NSNumber==user,let addr=address(peer) else {return nil}
            let allowed=panelHosts.contains(addr) && addr != dns &&
                addr.split(separator:":")[0].split(separator:".").dropFirst().elementsEqual(dns.split(separator:":")[0].split(separator:".").dropFirst())
            return ["name":peer["HostName"] as? String ?? addr,"url":"https://"+addr+"/","online":peer["Online"] as? Bool ?? false,"panel":allowed]
        }
    }
}
func qrImage(_ url:String) -> NSImage? {
    guard let q=CIFilter(name:"CIQRCodeGenerator") else {return nil}
    q.setValue(Data(url.utf8),forKey:"inputMessage");q.setValue("M",forKey:"inputCorrectionLevel")
    guard let ci=q.outputImage?.transformed(by:.init(scaleX:8,y:8)),
          let cg=CIContext().createCGImage(ci,from:ci.extent) else {return nil}
    return NSImage(cgImage:cg,size:NSSize(width:192,height:192))
}
// One local diagnostic per app instance. Contains only the last request's
// progress labels and timing, never message bodies, chat IDs or credentials.
enum SendStatus {
    static let url=FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0]
        .appendingPathComponent("PocketCodex/last-send.txt")
    static func clear(){try? FileManager.default.removeItem(at:url)}
    static func write(_ labels:[String]){
        guard FileManager.default.fileExists(atPath:url.deletingLastPathComponent().path) else {return}
        let body=labels.suffix(16).joined(separator:"\n")
        try? Data(body.utf8).write(to:url,options:.atomic)
        try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:url.path)
    }
}
final class Controller:NSObject,NSApplicationDelegate {
    let relay=Relay(Bundle.main.resourceURL!.appendingPathComponent("Web"),History(),
                    FileManager.default.urls(for:.applicationSupportDirectory,in:.userDomainMask)[0].appendingPathComponent("PocketCodex/devices.json"))
    var window:NSWindow!
    var service:Process?
    var link="",connecting=false,ready=false
    var showingPairCode=false
    var refreshTimer:Timer?
    let title=NSTextField(labelWithString:"Pocket"), subtitle=NSTextField(labelWithString:"")
    let network=NSTextField(wrappingLabelWithString:"正在启动本机服务…")
    let lockedSwitch=NSButton(checkboxWithTitle:"允许锁屏发送",target:nil,action:nil)
    let statusLine=NSTextField(wrappingLabelWithString:"等待手机发送消息")
    let auth=NSTextField(labelWithString:""), address=NSTextField(labelWithString:"")
    let image=NSImageView(),code=NSTextField(labelWithString:""),hint=NSTextField(wrappingLabelWithString:"")
    let retry=NSButton(), pair=NSButton(), local=NSButton(), security=NSButton(), revoke=NSButton()
    func applicationDidFinishLaunching(_ notification:Notification) {
        SendStatus.clear()
        var labels=[String]()
        relay.onStage={ stage in
            if stage.hasSuffix("Mac 已收到，正在打开对话") {labels.removeAll()}
            labels.append(stage)
            SendStatus.write(labels)
        }
        let w=NSWindow(contentRect:NSRect(x:0,y:0,width:550,height:511),styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        w.title="Pocket · Codex 手机接力";window=w;w.isReleasedWhenClosed=false
        let view=w.contentView!
        func put(_ v:NSView,_ x:Int,_ y:Int,_ width:Int,_ height:Int) {
            v.frame=NSRect(x:x,y:511-y-height,width:width,height:height);view.addSubview(v)
        }
        func button(_ b:NSButton,_ label:String,_ action:Selector,_ x:Int,_ y:Int,_ width:Int) {
            b.bezelStyle = .rounded;b.title=label;b.target=self;b.action=action;put(b,x,y,width,33)
        }
        title.font = .systemFont(ofSize:30,weight:.bold);put(title,26,22,205,40)
        subtitle.stringValue=relay.name+"  ·  Codex 手机接力";subtitle.textColor = .secondaryLabelColor
        put(subtitle,28,66,490,20)
        button(retry,"连接手机网络",#selector(connect),382,24,145)
        image.wantsLayer=true;image.layer?.backgroundColor=NSColor.white.cgColor
        image.layer?.cornerRadius=12;image.imageScaling = .scaleNone
        put(image,28,107,218,218)
        network.font = .systemFont(ofSize:15,weight:.semibold);put(network,268,112,258,61)
        hint.stringValue="手机与 Mac 连接同一个 Tailscale 网络，用相机扫码。每台 Mac 只需单独配对一次。"
        hint.textColor = .secondaryLabelColor;put(hint,268,176,250,64)
        code.font = .monospacedSystemFont(ofSize:18,weight:.semibold);put(code,268,248,260,28)
        button(pair,"生成配对码",#selector(generate),262,287,128)
        button(revoke,"撤销所有配对",#selector(removeAll),390,287,140)
        address.isSelectable=true;address.font = .monospacedSystemFont(ofSize:12,weight:.regular)
        put(address,28,340,500,23)
        auth.textColor = .secondaryLabelColor;put(auth,28,373,495,21)
        button(security,"允许辅助功能",#selector(allow),21,404,136)
        button(local,"本机预览",#selector(preview),161,404,113)
        lockedSwitch.state=LocalCodex.enabled ? .on : .off
        lockedSwitch.target=self;lockedSwitch.action=#selector(toggleLocked)
        put(lockedSwitch,305,407,203,25)
        statusLine.font = .systemFont(ofSize:12,weight:.medium)
        statusLine.isSelectable=true;put(statusLine,28,447,499,55)
        w.center();w.makeKeyAndOrderFront(nil);NSApp.activate(ignoringOtherApps:true)
        let menu=NSMenu(),main=NSMenuItem();menu.addItem(main);main.submenu=NSMenu()
        main.submenu?.addItem(withTitle:"退出 Pocket",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        let edit=NSMenuItem();menu.addItem(edit);edit.submenu=NSMenu(title:"编辑")
        edit.submenu?.addItem(withTitle:"复制",action:#selector(NSText.copy(_:)),keyEquivalent:"c")
        NSApp.mainMenu=menu
        update()
        refreshTimer=Timer.scheduledTimer(withTimeInterval:2,repeats:true){[weak self] _ in self?.update()}
        Timer.scheduledTimer(withTimeInterval:45,repeats:true){[weak self] _ in self?.refreshPeers()}
        do {
            try relay.start { error in
                DispatchQueue.main.async {
                    if let error=error {self.network.stringValue="启动失败，端口可能已占用。"+error;return}
                    self.ready=true;self.connect()
                }
            }
        } catch {network.stringValue="端口启动失败，请检查 Pocket 是否已运行。"}
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool)->Bool {window.makeKeyAndOrderFront(nil);return true}
    func applicationWillTerminate(_ notification:Notification) {if let p=service,p.isRunning {p.terminate()};relay.listener?.cancel();SendStatus.clear()}
    func update(){
        retry.isEnabled=ready && !connecting && service==nil;pair.isEnabled=ready && !link.isEmpty
        local.isEnabled=ready;security.isEnabled = !AXIsProcessTrusted()
        relay.queue.async {
            let expired=self.relay.expiry<Date() || self.relay.code.isEmpty
            let summary=self.relay.lastStatus
            let count=self.relay.sessions.values.filter{$0>self.relay.now}.count
            DispatchQueue.main.async {
                self.statusLine.stringValue=summary
                self.auth.stringValue="已配对 \(count) 台  ·  "+(LocalCodex.enabled && LocalCodex.screenLocked ? "锁屏发送已开启 · 本机 Codex 队列" : !self.relay.history.hasRoutes ? "仅可阅读，请更新 ChatGPT 并打开 Codex 对话" : AXIsProcessTrusted() ? "可发送，请保持 Mac 唤醒并解锁":"当前仅可阅读，发送需允许辅助功能")
                if self.link.isEmpty {
                    self.image.image=nil;self.code.stringValue="";self.showingPairCode=false
                } else if (expired && self.showingPairCode) || self.image.image==nil {
                    self.showingPairCode=false
                    self.network.stringValue="手机入口已开启\n已配对的浏览器可直接打开。"
                    self.hint.stringValue="用同一浏览器打开下方网址，建议存为书签。新设备请点“生成配对码”。"
                    self.image.image=qrImage(self.link)
                    self.code.stringValue="固定入口"
                }
            }
        }
    }
    @objc func toggleLocked(){
        if lockedSwitch.state == .off {
            UserDefaults.standard.removeObject(forKey:LocalCodex.preference)
            return
        }
        let alert=NSAlert()
        alert.messageText="允许已配对的手机在锁屏时发起任务？"
        alert.informativeText="锁屏时使用当前账号的本机 Codex 后台。即使未授予辅助功能，已配对设备也能提交指令。需要人工确认的操作不会由 Pocket 批准。关闭此选项不会取消已提交的任务。"
        alert.addButton(withTitle:"允许");alert.addButton(withTitle:"取消")
        guard alert.runModal() == .alertFirstButtonReturn else {lockedSwitch.state = .off;return}
        lockedSwitch.isEnabled=false
        DispatchQueue.global().async {
            let success=(try? LocalCodex.enable()) != nil
            DispatchQueue.main.async {
                self.lockedSwitch.isEnabled=true;self.lockedSwitch.state=success ? .on : .off
                if !success {let error=NSAlert();error.messageText="请更新 ChatGPT、检查 Codex 登录后重试。";error.runModal()}
            }
        }
    }
    func refreshPeers(){
        guard service != nil,let path=tailPath() else {return}
        DispatchQueue.global().async {
            guard let info=try? NetworkInfo(readStatus(path,["status","--json"])) else {return}
            self.relay.queue.async {if self.relay.host==info.host {self.relay.peers=info.peers}}
        }
    }
    @objc func connect(){
        guard !connecting,service==nil,ready else {return}
        connecting=true;network.stringValue="正在连接 Tailscale…";update()
        DispatchQueue.global().async {
            do {
                guard let path=tailPath() else {throw Failure("请安装 Tailscale，并用同一账号连接手机和 Mac。")}
                let info=try NetworkInfo(readStatus(path,["status","--json"]))
                let cfg=try readStatus(path,["serve","status","--json"])
                guard let remotePort=info.host.split(separator:":").last else {throw Failure("手机入口地址无效。")}
                guard !serveConfigs(cfg).contains(where:{ ($0["TCP"] as? Object)?[String(remotePort)] != nil }) else {throw Failure("Tailscale 的 \(remotePort) 端口已占用，未修改原服务。")}
                let p=Process();p.executableURL=URL(fileURLWithPath:path)
                p.environment=ProcessInfo.processInfo.environment.merging(["TAILSCALE_BE_CLI":"1"]){_,new in new}
                p.arguments=["serve","--https=\(remotePort)","http://"+localHost]
                p.standardInput=FileHandle.nullDevice;p.standardOutput=FileHandle.nullDevice;p.standardError=FileHandle.nullDevice
                p.terminationHandler={_ in DispatchQueue.main.async {
                    guard self.service===p else {return}
                    self.service=nil;self.link="";self.connecting=false;self.address.stringValue=""
                    self.relay.queue.async{self.relay.host="";self.relay.code=""}
                    self.network.stringValue="连接已停止。请检查 Tailscale Serve 权限和 HTTPS 设置。";self.update()
                }}
                try p.run()
                DispatchQueue.main.async {
                    self.service=p
                    DispatchQueue.global().async {
                        for _ in 0..<12 {
                            Thread.sleep(forTimeInterval:0.7)
                            if !p.isRunning {break}
                            if let cfg=try? readStatus(path,["serve","status","--json"]),
                               proxyReady(cfg,info.host) {
                                self.relay.queue.async {self.relay.host=info.host;self.relay.peers=info.peers}
                                DispatchQueue.main.async {
                                    guard p.isRunning else {return}
                                    self.connecting=false;self.link="https://"+info.host+"/"
                                    self.network.stringValue="手机入口已开启\n配对码 5 分钟内有效，仅可用一次。"
                                    self.address.stringValue=self.link;self.update()
                                    self.relay.queue.async {
                                        if !self.relay.sessions.values.contains(where:{$0>self.relay.now}) {
                                            DispatchQueue.main.async { self.generate() }
                                        }
                                    }
                                }
                                return
                            }
                        }
                        if p.isRunning {p.terminate()}
                    }
                }
            } catch {
                DispatchQueue.main.async { self.connecting=false;self.network.stringValue=(error as? Failure)?.message ?? "启动 Tailscale 失败";self.update() }
            }
        }
    }
    @objc func generate(){
        let base=link
        guard !base.isEmpty else {return}
        relay.queue.async {
            let pin=self.relay.renew()
            DispatchQueue.main.async {
                guard self.link==base else {return}
                self.showingPairCode=true
                self.network.stringValue="新设备配对\n配对码 5 分钟内有效，仅可用一次。"
                self.hint.stringValue="手机连接同一 Tailscale 网络，在常用浏览器内配对。以后打开固定网址即可。"
                self.image.image=qrImage(base+"#"+pin)
                self.code.stringValue=String(pin.prefix(4))+" "+String(pin.dropFirst(4).prefix(4))+" "+String(pin.suffix(4))
            }
        }
    }
    @objc func preview(){
        relay.queue.async {
            let pin=self.relay.renew()
            DispatchQueue.main.async {
                self.image.image=nil;self.code.stringValue=""
                NSWorkspace.shared.open(URL(string:"http://"+localHost+"/#"+pin)!)
            }
        }
    }
    @objc func removeAll(){
        let alert=NSAlert();alert.messageText="撤销所有设备的配对？";alert.informativeText="已经提交给 Codex 的任务会继续运行。"
        alert.addButton(withTitle:"撤销");alert.addButton(withTitle:"取消")
        guard alert.runModal() == .alertFirstButtonReturn else {return}
        relay.queue.async {
            do {try self.relay.revoke()} catch {DispatchQueue.main.async {self.network.stringValue="无法清除配对记录，请检查文件权限。"}}
        }
    }
    @objc func allow(){
        let opts=[kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String:true] as CFDictionary
        _=AXIsProcessTrustedWithOptions(opts)
        NSWorkspace.shared.open(URL(string:"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
    }
}
