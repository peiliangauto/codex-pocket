import Cocoa
import ApplicationServices

func onUI<T>(_ block: () throws -> T) rethrows -> T {
    if Thread.isMainThread { return try block() }
    return try DispatchQueue.main.sync(execute:block)
}
func locked() -> Bool {
    guard let session = CGSessionCopyCurrentDictionary() as? Object else { return true }
    return session["CGSSessionScreenIsLocked"] as? Bool == true || session["kCGSessionOnConsoleKey"] as? Bool == false
}
func normalized(_ text:String) -> String {
    text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n").trimmingCharacters(in:.whitespacesAndNewlines)
}
struct Desktop {
    static let bundle = "com.openai.codex"
    static func attr(_ el:AXUIElement,_ key:String) -> CFTypeRef? {
        var result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el,key as CFString,&result) == .success else {return nil}
        return result
    }
    static func string(_ value:CFTypeRef?) -> String? {
        if let text=value as? String { return text }
        return (value as? NSAttributedString)?.string
    }
    static func element(_ value:CFTypeRef?) -> AXUIElement? {
        guard let value=value,CFGetTypeID(value)==AXUIElementGetTypeID() else {return nil}
        return (value as! AXUIElement)
    }
    // Chromium may surround the editable text with invisible caret placeholders.
    static func clean(_ raw:String) -> String {
        normalized(raw).trimmingCharacters(in:CharacterSet(charactersIn:"\u{200B}\u{FEFF}").union(.whitespacesAndNewlines))
    }
    static func entireText(_ field:AXUIElement) -> String? {
        let value=string(attr(field,kAXValueAttribute)).map(clean)
        if let value=value,!value.isEmpty {return value}
        guard let count=(attr(field,kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue,
              (1...25000).contains(count) else {return value}
        var range=CFRange(location:0,length:count)
        guard let param=AXValueCreate(.cfRange,&range) else {return value}
        var result:CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(field,kAXStringForRangeParameterizedAttribute as CFString,param,&result)==AXError.success else {return value}
        return string(result).map(clean) ?? value
    }
    // Avoid search bars, rename fields, password fields and code editors.
    // Prefer the DOM identity of the rich text composer; otherwise accept only
    // a unique, enabled multiline editor in the foreground window.
    static func composerRank(role:String,classes:[String],label:String) -> Int {
        let words=classes.map{$0.lowercased()}
        guard ["AXTextArea","AXTextField","AXGroup"].contains(role) else {return 0}
        let description=label.lowercased()
        if ["search","find","rename","terminal","搜索","查找","重命名","终端"].contains(where:description.contains) ||
            words.contains(where:{$0.contains("monaco") || $0.contains("cm-content") || $0.contains("xterm")}) {return 0}
        if words.contains(where:{$0=="prosemirror" || $0=="tiptap" || $0.contains("composer-input") || $0=="prompt-textarea"}) {return 2}
        if ["codex","follow-up","ask anything","追加","输入消息","后续","给我发消息","询问任何问题"].contains(where:description.contains) {return 2}
        return role=="AXTextArea" ? 1:0
    }
    static func rank(_ el:AXUIElement) -> Int {
        guard let role=attr(el,kAXRoleAttribute) as? String,
              ["AXTextArea","AXTextField","AXGroup"].contains(role),
              attr(el,kAXSubroleAttribute) as? String != "AXSecureTextField",
              attr(el,kAXEnabledAttribute) as? Bool != false else {return 0}
        var classes=attr(el,"AXDOMClassList") as? [String] ?? []
        if let domID=attr(el,"AXDOMIdentifier") as? String {classes.append(domID)}
        let label=role != "AXGroup" ? [kAXDescriptionAttribute,kAXPlaceholderValueAttribute,kAXTitleAttribute].compactMap {string(attr(el,$0))}.joined(separator:" ") : ""
        let multiline=role=="AXTextField" && attr(el,"AXMultiline") as? Bool==true
        return composerRank(role:multiline ? "AXTextArea" : role,classes:classes,label:label)
    }
    static func active(_ app:NSRunningApplication) -> Bool {
        onUI {NSWorkspace.shared.frontmostApplication?.processIdentifier==app.processIdentifier} && !locked()
    }
    static func focus(_ root:AXUIElement) -> AXUIElement? {
        var current=element(attr(root,kAXFocusedUIElementAttribute))
        for _ in 0..<5 {
            guard let el=current else {break}
            if rank(el)>0 {return el}
            current=element(attr(el,kAXParentAttribute))
        }
        return nil
    }
    // Class names and placeholders vary between desktop releases. A focused
    // multiline editor is usable without a full AX tree walk when AppKit also
    // exposes its editable insertion range. Exclude search/terminal controls.
    static func focusedEditor(_ root:AXUIElement) -> AXUIElement? {
        guard let field=focus(root) else {return nil}
        if rank(field)==2 {return field}
        guard (attr(field,kAXRoleAttribute) as? String=="AXTextArea" || attr(field,"AXMultiline") as? Bool==true),
              attr(field,kAXSelectedTextRangeAttribute) != nil,
              attr(field,"AXEditable") as? Bool != false else {return nil}
        return field
    }
    static func focusedDraft(_ root:AXUIElement,_ expected:String) -> AXUIElement? {
        guard !clean(expected).isEmpty else {return nil}
        var node=element(attr(root,kAXFocusedUIElementAttribute))
        for _ in 0..<4 {
            guard let field=node else {break}
            if let role=attr(field,kAXRoleAttribute) as? String,
               ["AXTextArea","AXTextField","AXGroup"].contains(role),
               attr(field,kAXSubroleAttribute) as? String != "AXSecureTextField",
               attr(field,kAXEnabledAttribute) as? Bool != false,
               attr(field,"AXEditable") as? Bool != false,
               canSubmit(expected:expected,actual:entireText(field),withPhotos:false) {
                return field
            }
            node=element(attr(field,kAXParentAttribute))
        }
        return nil
    }
    // On long threads the AX tree walk may time out before it gets to the
    // composer. Hit testing only identifies candidates; never click by position.
    static func visibleEditor(_ root:AXUIElement,_ window:AXUIElement,expected:String?=nil) -> AXUIElement? {
        var position=CGPoint.zero,size=CGSize.zero
        guard let p=attr(window,kAXPositionAttribute),let s=attr(window,kAXSizeAttribute),
              CFGetTypeID(p)==AXValueGetTypeID(),CFGetTypeID(s)==AXValueGetTypeID(),
              AXValueGetValue(p as! AXValue,.cgPoint,&position),
              AXValueGetValue(s as! AXValue,.cgSize,&size),size.height>180,size.width>180 else {return nil}
        var matches=[AXUIElement]()
        let until=ProcessInfo.processInfo.systemUptime+1.7
        for above in [90.0,125,65,165,215,265] where above<size.height*0.55 {
            for ratio in [0.60,0.44,0.76,0.28] {
                guard ProcessInfo.processInfo.systemUptime<until else {return nil}
                var node:AXUIElement?
                guard AXUIElementCopyElementAtPosition(root,Float(position.x+size.width*ratio),
                      Float(position.y+size.height-above),&node) == .success else {continue}
                for _ in 0..<7 {
                    guard let candidate=node,let role=attr(candidate,kAXRoleAttribute) as? String,
                          !["AXButton","AXWindow","AXDialog","AXWebArea","AXToolbar","AXSheet"].contains(role) else {break}
                    if matches.contains(where:{CFEqual($0,candidate)}) {break}
                    let quality=rank(candidate)
                    if quality>0 {
                        guard let owner=element(attr(candidate,kAXWindowAttribute)),CFEqual(window,owner),
                              attr(candidate,"AXEditable") as? Bool != false else {break}
                        if let text=expected {
                            guard canSubmit(expected:text,actual:entireText(candidate),withPhotos:false) else {break}
                        } else if quality<2 {break}
                        matches.append(candidate)
                        if matches.count>1 {return nil}
                        break
                    }
                    node=element(attr(candidate,kAXParentAttribute))
                }
            }
        }
        return matches.first
    }
    static func sendLabel(_ raw:String) -> Bool {
        let label=clean(raw).lowercased()
        let actions=["send","send message","send prompt","submit prompt","submit message","发送","发送消息","发送提示","发送提示词","发送指令","提交提示词"]
        let endings=[""," (enter)"," (return)","（回车）"," (↵)"," (⌘↵)"," ⏎","（enter）"," (⌘enter)"," (⌘return)"," (⏎)"," (⌘⏎)"]
        return actions.contains { action in endings.contains { action+$0==label } }
    }
    // Confine the lookup to a small container immediately around the editor.
    // Never act on a transcript button, toolbar or confirmation dialog.
    static func nearbySend(_ field:AXUIElement) -> AXUIElement? {
        var parent=field
        let stop=ProcessInfo.processInfo.systemUptime+0.7
        var budget=220
        for _ in 0..<7 {
            guard let container=element(attr(parent,kAXParentAttribute)),
                  ["AXGroup","AXGenericElement","AXForm","AXScrollArea"].contains(attr(container,kAXRoleAttribute) as? String ?? ""),
                  var nodes=attr(container,kAXChildrenAttribute) as? [AXUIElement] else {return nil}
            var found:AXUIElement?
            while let node=nodes.popLast() {
                budget-=1
                guard budget>=0,ProcessInfo.processInfo.systemUptime<stop else {return nil}
                if CFEqual(node,parent) {continue}
                let role=attr(node,kAXRoleAttribute) as? String
                if role=="AXButton" {
                    let label=[kAXDescriptionAttribute,kAXTitleAttribute,kAXHelpAttribute].compactMap {string(attr(node,$0))}.first{!clean($0).isEmpty}
                    guard let label=label,sendLabel(label) else {continue}
                    guard found==nil else {return nil}
                    found=node
                } else if role=="AXGroup" || role=="AXGenericElement" {
                    if let children=attr(node,kAXChildrenAttribute) as? [AXUIElement] {
                        nodes.append(contentsOf:children)
                    }
                } else if role=="AXTextArea" || role=="AXWebArea" || role=="AXDialog" || role=="AXList" {
                    return nil
                }
            }
            if let button=found {return button}
            parent=container
        }
        return nil
    }
    static func commit(_ field:AXUIElement,_ app:NSRunningApplication,_ progress:(String)->Void,
                       _ valid:() throws ->Bool) throws {
        guard try valid() else {throw Failure("发送前无法核对输入框内容，未提交。",409)}
        Thread.sleep(forTimeInterval:0.35)
        var button=nearbySend(field)
        if button==nil {
            Thread.sleep(forTimeInterval:0.25)
            button=nearbySend(field)
        }
        if let button=button {
            for _ in 0..<12 {
                if attr(button,kAXEnabledAttribute) as? Bool==true {break}
                Thread.sleep(forTimeInterval:0.12)
            }
            guard let verified=nearbySend(field),CFEqual(verified,button),
                  attr(button,kAXEnabledAttribute) as? Bool==true,try valid(),active(app) else {
                throw Failure("发送按钮未就绪或草稿已变，未提交。请核对 Mac 输入框。",409)
            }
            progress("已核对正文，正在点击发送")
            let result=AXUIElementPerformAction(button,kAXPressAction as CFString)
            // A timeout can follow a successful press. Do not send Return too.
            if result == .success || result == .cannotComplete {return}
            throw Failure("未能操作发送按钮，请检查 Mac 上的草稿。",409)
        }
        guard try valid() else {throw Failure("回车前对话或正文已变化，未发送。",409)}
        progress("已核对正文，正在按回车")
        try key(36,app)
    }
    static func savedClipboard() -> ([NSPasteboardItem],Int) {
        onUI {
            let board=NSPasteboard.general
            let old=(board.pasteboardItems ?? []).map { item -> NSPasteboardItem in
                let copy=NSPasteboardItem()
                for t in item.types { if let data=item.data(forType:t) { copy.setData(data,forType:t) } }
                return copy
            }
            return (old,board.changeCount)
        }
    }
    static func restoreClipboard(_ saved:([NSPasteboardItem],Int),_ version:Int) {
        onUI {
            let board=NSPasteboard.general
            if board.changeCount==version && version != saved.1 {
                board.clearContents()
                if !saved.0.isEmpty {board.writeObjects(saved.0)}
            }
        }
    }
    static func matchesCopy(_ expected:String,_ copied:String?,before:Int,after:Int) -> Bool {
        before != after && !clean(expected).isEmpty && canSubmit(expected:expected,actual:copied,withPhotos:false)
    }
    // Some Electron editors expose neither AXValue nor AXSelectedText.
    // Only verify in a stable focused editor. A stale clipboard is never evidence.
    static func copyMatches(_ app:NSRunningApplication,_ field:AXUIElement,_ expected:String,
                            _ version:inout Int,_ stable:()->Bool) throws -> Bool {
        guard stable(),rank(field)>0,!clean(expected).isEmpty,
              onUI({NSPasteboard.general.changeCount})==version else {return false}
        if let body=entireText(field),!body.isEmpty,body != clean(expected) {return false}
        try key(0,app,command:true)
        Thread.sleep(forTimeInterval:0.12)
        guard stable(),onUI({NSPasteboard.general.changeCount})==version else {return false}
        try key(8,app,command:true)
        for _ in 0..<14 {
            Thread.sleep(forTimeInterval:0.07)
            guard stable() else {return false}
            let before=version
            let (change,value)=onUI { () -> (Int,String?) in
                let board=NSPasteboard.general
                return (board.changeCount,board.changeCount==before ? nil : board.string(forType:.string))
            }
            if change==before {continue}
            guard matchesCopy(expected,value,before:before,after:change) else {return false}
            version=change
            return stable() && onUI({NSPasteboard.general.changeCount})==change
        }
        return false
    }
    static func submitDraft(_ app:NSRunningApplication,_ root:AXUIElement,_ target:Destination,
                            _ text:String,_ progress:(String)->Void) throws {
        // This path is reachable only before any paste or Return event.
        guard active(app),target.isCurrent,let window=element(attr(root,kAXFocusedWindowAttribute)),
              let link=try target.draftLink(text) else {
            throw Failure("未找到输入框，无法安全预填。请检查 Mac 上的目标对话。",409)
        }
        progress("正在用 ChatGPT 的本机链接预填正文")
        let (opened,_)=try open(link)
        guard opened.processIdentifier==app.processIdentifier else {throw Failure("ChatGPT 窗口已变化，未按回车。",409)}
        let until=ProcessInfo.processInfo.systemUptime+6
        var previous:AXUIElement?,didLook=false
        while ProcessInfo.processInfo.systemUptime<until {
            Thread.sleep(forTimeInterval:0.22)
            guard active(app),target.isCurrent,let front=element(attr(root,kAXFocusedWindowAttribute)),
                  CFEqual(window,front) else {throw Failure("预填后对话或窗口发生变化，未按回车。",409)}
            guard let current=focusedDraft(root,text) else {
                previous=nil
                if !didLook,ProcessInfo.processInfo.systemUptime>until-4.8 {
                    didLook=true
                    progress("正在查找包含完整预填正文的编辑框")
                    if let visible=visibleEditor(root,window,expected:text),active(app),target.isCurrent,
                       let currentWindow=element(attr(root,kAXFocusedWindowAttribute)),CFEqual(window,currentWindow),
                       canSubmit(expected:text,actual:entireText(visible),withPhotos:false) {
                        _=AXUIElementSetAttributeValue(visible,kAXFocusedAttribute as CFString,kCFBooleanTrue)
                    }
                }
                continue
            }
            if let previous=previous,CFEqual(previous,current),target.isCurrent {
                try commit(current,app,progress) {
                    guard active(app),target.isCurrent,let front=element(attr(root,kAXFocusedWindowAttribute)),
                          CFEqual(window,front),let draft=focusedDraft(root,text) else {return false}
                    return CFEqual(draft,current)
                }
                return
            }
            previous=current
        }
        if let field=focusedEditor(root) {
            func stable() -> Bool {
                guard active(app),target.isCurrent,let front=element(attr(root,kAXFocusedWindowAttribute)),
                      CFEqual(window,front),let current=focusedEditor(root) else {return false}
                return CFEqual(current,field)
            }
            progress("正在从输入框复制并核对预填正文")
            let saved=savedClipboard()
            var version=saved.1
            defer {restoreClipboard(saved,version)}
            return try commit(field,app,progress) {try copyMatches(app,field,text,&version,stable)}
        }
        throw Failure("预填后未找到可核对的编辑框，未提交。请检查 Mac 草稿。",409)
    }
    static func locate(_ root:AXUIElement) -> AXUIElement? {
        if let current=focusedEditor(root) {return current}
        guard let window=element(attr(root,kAXFocusedWindowAttribute)) else {return nil}
        if let visible=visibleEditor(root,window) {return visible}
        var stack=[window],plain=[AXUIElement](),strong=[AXUIElement]()
        let deadline=ProcessInfo.processInfo.systemUptime+2
        for _ in 0..<1800 {
            guard let node=stack.popLast() else {break}
            if ProcessInfo.processInfo.systemUptime>=deadline {return nil}
            let role=attr(node,kAXRoleAttribute) as? String
            if ["AXStaticText","AXButton","AXImage","AXLink","AXMenu","AXMenuBar","AXList","AXTable","AXOutline"].contains(role) {continue}
            if ["AXTextArea","AXTextField","AXGroup"].contains(role) {
                let score=rank(node)
                if score==2 {strong.append(node);continue}
                if score==1 {plain.append(node);continue}
            }
            if let children=attr(node,kAXChildrenAttribute) as? [AXUIElement] {
                stack.append(contentsOf:children)
            }
        }
        guard stack.isEmpty else {return nil}
        if strong.count==1 {return strong.first}
        guard strong.isEmpty,plain.count==1 else {return nil}
        if let focused=focus(root),CFEqual(focused,plain[0]) {return focused}
        // A plain contenteditable textbox can lose focus on route changes.
        // Only refocus it when AppKit reports it as an editable web control.
        guard let mode=attr(plain[0],"AXEditable") as? Bool,mode else {return nil}
        return plain[0]
    }
    static func key(_ code:CGKeyCode,_ app:NSRunningApplication,command:Bool = false) throws {
        guard active(app),let down=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:true),
              let up=CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:false) else {throw Failure("ChatGPT 已失去焦点，操作停止。",409)}
        down.flags=command ? .maskCommand : [];up.flags=[]
        down.postToPid(app.processIdentifier)
        Thread.sleep(forTimeInterval:0.045)
        up.postToPid(app.processIdentifier)
    }
    static func open(_ url:URL) throws -> (NSRunningApplication,AXUIElement) {
        let app=try onUI { () throws -> NSRunningApplication in
            guard let app=NSRunningApplication.runningApplications(withBundleIdentifier:bundle).first else {
                throw Failure("请先在 Mac 打开 ChatGPT。",409)
            }
            return app
        }
        let root=AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root,0.45)
        // Electron exposes web editors to assistive apps on request.
        _=AXUIElementSetAttributeValue(root,"AXManualAccessibility" as CFString,kCFBooleanTrue)
        _=AXUIElementSetAttributeValue(root,"AXEnhancedUserInterface" as CFString,kCFBooleanTrue)
        let opened=DispatchSemaphore(value:0)
        let pid=app.processIdentifier
        try onUI {
            guard let path=app.bundleURL else {throw Failure("无法找到 ChatGPT 应用。",409)}
            let config=NSWorkspace.OpenConfiguration()
            config.activates=true
            NSWorkspace.shared.open([url],withApplicationAt:path,configuration:config) { result,error in
                if error==nil,result?.processIdentifier==pid {opened.signal()}
            }
        }
        guard opened.wait(timeout:.now()+6) == .success else {
            throw Failure("ChatGPT 未确认已打开目标页面，未提交。",409)
        }
        return (app,root)
    }
    static func isBlank(_ field:AXUIElement) -> Bool {
        if let value=entireText(field) {
            if !value.isEmpty {return false}
            if let count=(attr(field,kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue,count>1 {
                return false
            }
            return true
        }
        return (attr(field,kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue==0
    }
    static func findEditor(_ target:Destination,_ app:NSRunningApplication,_ root:AXUIElement,_ progress:(String)->Void,allowDraft:Bool) throws -> AXUIElement? {
        let start=ProcessInfo.processInfo.systemUptime
        var stable:TimeInterval?
        var lastIssue=target.id=="new" ? "未能核对新对话的项目目录。" : "未能核对当前对话 ID。"
        while ProcessInfo.processInfo.systemUptime<start+14 {
            Thread.sleep(forTimeInterval:0.16)
            guard !locked() else {throw Failure("Mac 已锁定，未发送。",409)}
            guard active(app) else {
                stable=nil;lastIssue="ChatGPT 没有切到前台。";continue
            }
            let match=target.match
            if match != .verified {
                stable=nil
                switch match {
                case .wrongAccount:throw Failure("ChatGPT 登录账号已变更，已停止。",409)
                case .wrongProject:lastIssue="ChatGPT 选中的项目与手机目录不同。"
                case .wrongPage:lastIssue=target.id=="new" ? "未确认 ChatGPT 已进入新建页。" : "桌面当前对话 ID 不匹配。"
                default:lastIssue="暂时读不到桌面页面状态。"
                }
                continue
            }
            let now=ProcessInfo.processInfo.systemUptime
            if stable==nil {stable=now;continue}
            guard now-(stable ?? now)>0.45 else {continue}
            progress("对话已打开，正在定位输入框")
            guard let candidate=locate(root) else {
                lastIssue="对话已打开，但没有识别到消息输入框。请检查弹窗或编辑器。"
                if allowDraft,now-start>3,active(app),target.isCurrent,
                   attr(root,kAXFocusedWindowAttribute) != nil {return nil}
                continue
            }
            guard active(app),target.isCurrent else {stable=nil;continue}
            if focus(root).map({CFEqual($0,candidate)}) != true {
                _=AXUIElementSetAttributeValue(candidate,kAXFocusedAttribute as CFString,kCFBooleanTrue)
                Thread.sleep(forTimeInterval:0.18)
            }
            guard let current=focus(root),CFEqual(current,candidate) else {
                if allowDraft,now-start>3,isBlank(candidate) {return nil}
                lastIssue="对话已打开，但输入框没有获得焦点。";continue
            }
            return current
        }
        throw Failure(lastIssue+" 未粘贴，未按回车。",409)
    }
    static func isLegacyMarker(_ text:String) -> Bool {
        clean(text).range(of:"(?i)Pocket-[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}",options:.regularExpression) != nil
    }
    static func canSubmit(expected:String,actual:String?,withPhotos:Bool) -> Bool {
        guard let actual=actual,!isLegacyMarker(actual),!isLegacyMarker(expected) else {return false}
        if expected.isEmpty {return withPhotos && clean(actual).isEmpty}
        return !clean(expected).isEmpty && clean(actual)==clean(expected)
    }
    static func sameDraft(_ id:String,_ text:String,_ body:String?,_ hasPhotos:Bool) -> Bool {
        id != "new" && !hasPhotos && !clean(text).isEmpty && canSubmit(expected:text,actual:body,withPhotos:false)
    }
    static func selectionMatches(_ field:AXUIElement,_ expected:String) -> Bool {
        let body=entireText(field)
        let selected=string(attr(field,kAXSelectedTextAttribute))
        var range=CFRange()
        var full=false
        if let raw=attr(field,kAXSelectedTextRangeAttribute),CFGetTypeID(raw)==AXValueGetTypeID(),
           AXValueGetValue(raw as! AXValue,.cfRange,&range), range.location==0 {
            let count=(attr(field,kAXNumberOfCharactersAttribute) as? NSNumber)?.intValue
            full=range.length>0 && range.length==(count ?? expected.utf16.count)
        }
        return verifiedSelection(expected:expected,body:body,selected:selected,full:full)
    }
    static func verifiedSelection(expected:String,body:String?,selected:String?,full:Bool) -> Bool {
        let target=clean(expected)
        guard !target.isEmpty else {return false}
        let content=body.map(clean) ?? ""
        if !content.isEmpty && content != target {return false}
        if let actual=selected,!clean(actual).isEmpty {return clean(actual)==target}
        return full && content==target
    }
    // Only observe Codex clipboard image names, never arbitrary files.
    static func clipboardFiles() -> Set<URL> {
        let files=try? FileManager.default.contentsOfDirectory(at:FileManager.default.temporaryDirectory,includingPropertiesForKeys:nil)
        return Set((files ?? []).filter(Photo.clipboardFile))
    }
    static func attachmentCount(_ field:AXUIElement) -> Int {
        var ancestor=field
        for _ in 0..<5 {
            guard let parent=element(attr(ancestor,kAXParentAttribute)),
                  (attr(parent,kAXRoleAttribute) as? String) != "AXWebArea" else {break}
            ancestor=parent
        }
        var stack=[ancestor],count=0
        let end=ProcessInfo.processInfo.systemUptime+0.45
        for _ in 0..<240 {
            guard let node=stack.popLast(),ProcessInfo.processInfo.systemUptime<end else {break}
            let role=attr(node,kAXRoleAttribute) as? String
            if role=="AXImage" {count+=1;continue}
            if role=="AXButton" {
                let label=((attr(node,kAXDescriptionAttribute) as? String) ?? (attr(node,kAXTitleAttribute) as? String) ?? "").lowercased()
                if ["remove attachment","remove image","移除图片","删除图片","移除附件","删除附件"].contains(where:label.contains) {count+=1}
                continue
            }
            if role != "AXStaticText",let children=attr(node,kAXChildrenAttribute) as? [AXUIElement] {
                stack.append(contentsOf:children.suffix(240))
            }
        }
        return count
    }
    static func send(_ id:String,_ folder:String,_ text:String,_ photos:[Photo],_ progress:@escaping (String)->Void) throws {
        guard AXIsProcessTrusted() else { throw Failure("请先在 Mac 的系统设置 → 隐私与安全性 → 辅助功能中允许 Pocket。",409) }
        guard !locked() else {throw Failure("请先解锁 Mac。",409)}
        guard !isLegacyMarker(text) else {throw Failure("检测到旧版定位文字，已停止发送。",409)}
        var target=try Destination(id,folder).prepared()
        let (app,root)=try open(target.link())
        if id=="new" {target.didOpenNewPage()}
        progress("正在核对前台窗口和目标对话")
        let allowDraft=photos.isEmpty && (try? target.draftLink(text)) != nil
        guard let field=try findEditor(target,app,root,progress,allowDraft:allowDraft) else {
            if let existing=focus(root),!isBlank(existing) {
                throw Failure("Mac 输入框有草稿或无法确认内容，已停止。",409)
            }
            return try submitDraft(app,root,target,text,progress)
        }
        guard let window=element(attr(root,kAXFocusedWindowAttribute)) else {throw Failure("无法核对窗口。",409)}
        func sameEditor() -> Bool {
            guard active(app),target.isCurrent,let current=focus(root),
                  let front=element(attr(root,kAXFocusedWindowAttribute)) else {return false}
            return CFEqual(current,field) && CFEqual(front,window)
        }
        func selectAndVerify(_ expected:String) throws -> Bool {
            guard sameEditor() else {return false}
            try key(0,app,command:true)
            for _ in 0..<12 {
                Thread.sleep(forTimeInterval:0.07)
                guard sameEditor() else {return false}
                if selectionMatches(field,expected) {return true}
            }
            return false
        }
        guard sameEditor() else {throw Failure("窗口或焦点发生变化，未发送。",409)}
        if !isBlank(field) {
            // A fresh, explicit phone submission can resume a matching text
            // draft left by an earlier stop. Never append or replace content.
            guard sameDraft(id,text,entireText(field),!photos.isEmpty),attachmentCount(field)==0 else {
                throw Failure("Mac 已有不同草稿、附件或无法确认内容，已停止。请先保存并清空 Mac 草稿。",409)
            }
            progress("Mac 已有相同正文，正在核对，不再粘贴")
            return try commit(field,app,progress) {
                sameEditor() && sameDraft(id,text,entireText(field),!photos.isEmpty)
            }
        }
        progress("输入框已确认，正在准备粘贴")
        let saved=savedClipboard()
        var boardVersion=saved.1
        defer {restoreClipboard(saved,boardVersion)}
        func write(_ photo:Photo?) throws {
            try onUI {
                let board=NSPasteboard.general
                guard board.changeCount==boardVersion else {throw Failure("剪贴板已被修改，未发送。",409)}
                board.clearContents()
                let ok=photo.map{board.setData($0.png,forType:.png)} ?? board.setString(text,forType:.string)
                boardVersion=board.changeCount
                guard ok else {throw Failure("无法写入剪贴板。")}
            }
        }
        for (i,photo) in photos.enumerated() {
            progress("正在粘贴第 \(i+1) 张图片")
            guard sameEditor(),isBlank(field) else {throw Failure("图片粘贴前窗口或草稿变化，未发送。",409)}
            let previous=clipboardFiles(),before=attachmentCount(field)
            try write(photo)
            guard sameEditor(),isBlank(field),onUI({NSPasteboard.general.changeCount==boardVersion}) else {throw Failure("窗口已变化，未发送。",409)}
            try key(9,app,command:true)
            var attached=false
            let end=ProcessInfo.processInfo.systemUptime+5
            while ProcessInfo.processInfo.systemUptime<end {
                Thread.sleep(forTimeInterval:0.25)
                guard sameEditor() else {break}
                let created=clipboardFiles().subtracting(previous)
                if created.contains(where:{ url in
                    guard let bytes=try? Photo.local(url.path),let (_,w,h)=try? Photo.source(bytes) else {return false}
                    return w==photo.width && h==photo.height
                }) || attachmentCount(field)>before {attached=true;break}
            }
            guard attached,sameEditor(),isBlank(field) else {
                throw Failure("未能确认图片已附上，未按回车。请检查 Mac 草稿并移除重复附件。",409)
            }
        }
        func exactContent() -> Bool {
            if text.isEmpty {return !photos.isEmpty && isBlank(field)}
            return canSubmit(expected:text,actual:entireText(field),withPhotos:!photos.isEmpty)
        }
        func submit() throws {
            try commit(field,app,progress) { sameEditor() && exactContent() }
        }
        if text.isEmpty && !photos.isEmpty {
            try submit()
            return
        }
        progress("正在粘贴正文")
        try write(nil)
        guard sameEditor(),isBlank(field),onUI({NSPasteboard.general.changeCount==boardVersion}) else {
            throw Failure("输入框或剪贴板已变化，已取消发送。",409)
        }
        try key(9,app,command:true)
        progress("正在核对粘贴结果")
        for _ in 0..<32 {
            Thread.sleep(forTimeInterval:0.1)
            guard sameEditor() else {throw Failure("粘贴后对话或焦点变化，未按回车。请检查 Mac 草稿。",409)}
            if canSubmit(expected:text,actual:entireText(field),withPhotos:!photos.isEmpty) {
                try submit()
                return
            }
        }
        // An editor may expose its contents only through AXSelectedText.
        if sameEditor(),(entireText(field) ?? "").isEmpty,try selectAndVerify(text),
           sameEditor(),selectionMatches(field,text),!isLegacyMarker(text) {
            try commit(field,app,progress) { sameEditor() && selectionMatches(field,text) }
            return
        }
        progress("正在从输入框复制并核对粘贴结果")
        try commit(field,app,progress) {try copyMatches(app,field,text,&boardVersion,sameEditor)}
    }
}
