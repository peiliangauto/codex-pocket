import Cocoa

if CommandLine.arguments.contains("--enable-locked") || CommandLine.arguments.contains("--check-locked") {
    do {
        let client=try LocalCodex()
        let binding=try client.binding(History())
        if CommandLine.arguments.contains("--enable-locked") {
            UserDefaults.standard.set(binding,forKey:LocalCodex.preference)
            UserDefaults.standard.synchronize()
        }
        print("codexLogin=ok lockedSend=\(LocalCodex.enabled && UserDefaults.standard.string(forKey:LocalCodex.preference)==binding)")
    } catch {print("本机 Codex 后台无法确认登录，请核对 ChatGPT 版本和账号。");exit(1)}
    exit(0)
}
if CommandLine.arguments.contains("--check") {
    do {
        let history=History(),chats=try history.chats()
        let db=try history.reader()
        _=try db.rows("SELECT rollout_ordinal,item_json,created_at_ms,item_type FROM thread_items LIMIT 0")
        _=try db.rows("SELECT status,rollout_ordinal FROM thread_turns LIMIT 0")
        print("chats=\(chats.count) routes=\(history.hasRoutes) history=ok")
        if CommandLine.arguments.contains("--projects") {
            let projects=history.projects(chats)
            var resolved=0,matches=0
            for folder in projects {
                var target=try Destination("new",folder).prepared()
                let items=URLComponents(url:try target.link(),resolvingAgainstBaseURL:false)?.queryItems
                if items?.contains(where:{$0.name=="projectId"})==true {resolved+=1}
                // Read-only diagnostic. Model an acknowledged open without navigation.
                target.didOpenNewPage()
                if target.isCurrent {matches+=1}
            }
            print("projectFolders=\(projects.count) resolvedIDs=\(resolved) simulatedNewPageMatches=\(matches)")
        }
        if let steps=try? String(contentsOf:SendStatus.url,encoding:.utf8) {print(steps)}
        exit(0)
    } catch {
        print((error as? Failure)?.message ?? "无法读取对话数据库。")
        exit(1)
    }
}

let app=NSApplication.shared
let delegate=Controller()
app.setActivationPolicy(.regular)
app.delegate=delegate
app.run()
