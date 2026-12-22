import Foundation

// Read the route only for the current renderer owner. A previous account can
// retain a matching route even after sign-out. Never search across owners.
struct Destination {
    let id:String
    let folder:String
    let root:String
    private var owner:String?
    private var projectID:String?
    private var newPageOpened=false
    init(_ id:String,_ folder:String,root:String=NSHomeDirectory()+"/.codex") {
        self.id=id; self.folder=folder; self.root=root
    }
    func link() throws -> URL {
        guard id=="new" || UUID(uuidString:id) != nil else {throw Failure("对话 ID 无效")}
        var u=URLComponents()
        u.scheme="codex";u.host="threads";u.path="/"+id
        if id=="new" {
            guard folder.hasPrefix("/") else {throw Failure("请选择本机项目。")}
            var items=[URLQueryItem(name:"path",value:folder)]
            if let projectID=projectID {items.append(URLQueryItem(name:"projectId",value:projectID))}
            u.queryItems=items
            u.percentEncodedQuery=u.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        }
        guard let url=u.url else {throw Failure("无法打开对话。")}
        return url
    }

    // Existing local threads only. This URL is handed directly to the ChatGPT
    // bundle, never sent through the phone browser or the HTTPS server.
    func draftLink(_ text:String) throws -> URL? {
        guard id != "new",!text.isEmpty,!Desktop.isLegacyMarker(text),!text.contains("\0"),
              var u=URLComponents(url:try link(),resolvingAgainstBaseURL:false) else {return nil}
        u.queryItems=[URLQueryItem(name:"prompt",value:text)]
        u.percentEncodedQuery=u.percentEncodedQuery?.replacingOccurrences(of:"+",with:"%2B")
        guard let url=u.url,url.absoluteString.utf8.count<=8192 else {return nil}
        return url
    }

    // Pin the renderer owner and exact project before opening the URL.
    // Desktop may keep the same root under different IDs in its two catalogs.
    struct Snapshot {
        let db:Reader
        let owner:String
        init(_ root:String) throws {
            db=try Reader(root+"/.codex-global-state.sqlite")
            _=try db.rows("BEGIN")
            guard let owner=try Self.setting(db,"electron-renderer-content-owner") as? String,
                  !owner.isEmpty,owner != "signed-out" else {throw Failure("请在 Mac 登录 ChatGPT。",409)}
            self.owner=owner
        }
        static func setting(_ db:Reader,_ key:String,_ scope:String="global") throws -> Any? {
            guard let raw=try db.rows("SELECT value FROM settings WHERE scope=? AND key=?",[scope,key]).first?.first else {return nil}
            return try JSONSerialization.jsonObject(with:Data(raw.utf8),options:.fragmentsAllowed)
        }
        func selected() throws -> String? {
            guard let item=try Self.setting(db,"electron-owner-value:selected-project:"+owner) as? Object,
                  item["type"] as? String=="local" else {return nil}
            return item["projectId"] as? String
        }
        func projects() throws -> [String:Object] {
            try Self.setting(db,"local-projects") as? [String:Object] ?? [:]
        }
    }
    static func sameFolder(_ a:String,_ b:String) -> Bool {
        guard a.hasPrefix("/"),b.hasPrefix("/") else {return false}
        func canonical(_ path:String) -> String {
            URL(fileURLWithPath:path).standardizedFileURL.resolvingSymlinksInPath().path
        }
        return canonical(a)==canonical(b)
    }
    func prepared() throws -> Destination {
        var destination=self
        let snapshot=try Snapshot(root)
        destination.owner=snapshot.owner
        guard id=="new" else {return destination}
        let projects=try snapshot.projects()
        let selected=try snapshot.selected()
        // Only send the ID understood by the active desktop project catalog.
        let candidates=projects.compactMap { key,project -> String? in
            guard !key.isEmpty,let first=(project["rootPaths"] as? [String])?.first,
                  Self.sameFolder(first,folder) else {return nil}
            return key
        }
        if candidates.count==1,selected.map({projects[$0] != nil})==true {
            destination.projectID=candidates[0]
        }
        return destination
    }
    mutating func didOpenNewPage() {
        newPageOpened = id=="new" && owner != nil
    }
    enum Match {case verified,wrongPage,wrongAccount,wrongProject,unavailable}
    func check() throws -> Match {
        let snapshot=try Snapshot(root)
        if let owner=owner,owner != snapshot.owner {return .wrongAccount}
        let record=try Snapshot.setting(snapshot.db,"desktop-last-route-v1","electron-owner-atoms:"+snapshot.owner)
        if let record=record {
            guard let route=record as? String ?? (record as? Object)?["route"] as? String,
                  let path=URLComponents(string:route)?.path,route.hasPrefix("/"),!route.hasPrefix("//") else {return .wrongPage}
            if id != "new" {
                return UUID(uuidString:id) != nil && path.lowercased()=="/local/"+id.lowercased() ? .verified : .wrongPage
            }
            guard path=="/" else {return .wrongPage}
        } else {
            // Some desktop builds remove this setting on the home composer.
            // Absence alone never authorizes a paste, including existing chats.
            guard id=="new",newPageOpened,owner==snapshot.owner,projectID != nil else {return .wrongPage}
        }
        guard let project=try snapshot.selected(),!project.isEmpty else {return .wrongProject}
        if let expected=projectID,project != expected {return .wrongProject}
        let projects=try snapshot.projects()
        var roots=projects[project]?["rootPaths"] as? [String] ?? []
        if roots.isEmpty {
            let state=try Reader(root+"/state_5.sqlite")
            roots=try state.rows("SELECT path FROM project_roots WHERE project_id=? ORDER BY position",[project]).compactMap{$0.first}
        }
        guard let first=roots.first,Self.sameFolder(first,folder) else {return .wrongProject}
        return .verified
    }
    var match:Match { (try? check()) ?? .unavailable }
    var isCurrent:Bool {match == .verified}
}
