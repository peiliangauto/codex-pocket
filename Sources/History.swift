import Foundation
import SQLite3

typealias Object = [String: Any]
struct Failure: Error {
    let message: String
    let status: Int
    init(_ message: String, _ status: Int = 400) { self.message = message; self.status = status }
}

final class Reader {
    private var db: OpaquePointer?
    private var snapshotPath:String?
    private static func idle(_ path:String) -> Bool {
        !["-wal","-shm","-journal"].contains { FileManager.default.fileExists(atPath:path+$0) }
    }
    private func checkSnapshot() throws {
        if let path=snapshotPath,!Self.idle(path) {throw Failure("Codex 正在打开数据库，请稍后重试。",503)}
    }
    init(_ path: String) throws {
        guard sqlite3_open_v2(path, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK else {
            sqlite3_close(db); db = nil
            throw Failure("无法读取 Codex 数据库，请在 Mac 上打开 ChatGPT 并创建一个 Codex 对话。", 503)
        }
        sqlite3_busy_timeout(db, 1200)
        // A closed WAL database may require writable sidecars even for a
        // read-only connection. Only use an immutable snapshot while idle.
        if ["state_5.sqlite","thread_history_1.sqlite"].contains(URL(fileURLWithPath:path).lastPathComponent),
           Self.idle(path),sqlite3_exec(db,"SELECT 1 FROM sqlite_master LIMIT 1",nil,nil,nil)==SQLITE_CANTOPEN,
           Self.idle(path) {
            sqlite3_close(db); db=nil
            let uri=URL(fileURLWithPath:path).absoluteString+"?immutable=1"
            guard sqlite3_open_v2(uri,&db,SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX | SQLITE_OPEN_URI,nil)==SQLITE_OK else {
                sqlite3_close(db);db=nil
                throw Failure("请在 Mac 打开 Codex 后重试。",503)
            }
            snapshotPath=path
        }
    }
    deinit { sqlite3_close(db) }
    func rows(_ sql: String, _ values: [String] = []) throws -> [[String]] {
        try checkSnapshot()
        var stmt: OpaquePointer?
        let err = Failure("Codex 数据库繁忙或版本不兼容，请稍后再试。", 503)
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { throw err }
        defer { sqlite3_finalize(stmt) }
        for (i, v) in values.enumerated() {
            sqlite3_bind_text(stmt, Int32(i+1), v, -1, unsafeBitCast(-1, to: sqlite3_destructor_type.self))
        }
        var result = [[String]]()
        while true {
            switch sqlite3_step(stmt) {
            case SQLITE_ROW:
                result.append((0..<sqlite3_column_count(stmt)).map {
                    sqlite3_column_text(stmt, $0).map { String(cString: $0) } ?? ""
                })
            case SQLITE_DONE: try checkSnapshot();return result
            default: throw err
            }
        }
    }
}

struct Chat {
    let id, title, folder: String
    let time: Int64
    let archived: Bool
    var object: Object { ["id":id,"title":title,"folder":folder,"time":time,"archived":archived] }
}
struct History {
    let root: String
    var hasRoutes:Bool { FileManager.default.fileExists(atPath:root+"/.codex-global-state.sqlite") }
    init(root: String = NSHomeDirectory() + "/.codex") { self.root = root }
    func chats() throws -> [Chat] {
        let db = try Reader(root + "/state_5.sqlite")
        let rows = try db.rows("""
        SELECT id,substr(coalesce(nullif(name,''),nullif(title,''),first_user_message),1,120),
               cwd, coalesce(updated_at_ms,updated_at*1000),archived
        FROM threads WHERE source IN ('vscode','cli') AND attached_thread_parent_id IS NULL
        ORDER BY 4 DESC
        """)
        return rows.compactMap { r in
            guard UUID(uuidString:r[0]) != nil else { return nil }
            return Chat(id:r[0],title:r[1].isEmpty ? "未命名对话" : r[1],folder:r[2],time:Int64(r[3]) ?? 0,archived:r[4]=="1")
        }
    }
    func projects(_ chats:[Chat]) -> [String] {
        var seen = Set<String>()
        return chats.compactMap { c in
            var dir: ObjCBool = false
            guard c.folder.hasPrefix("/"), seen.insert(c.folder).inserted,
                  FileManager.default.fileExists(atPath:c.folder,isDirectory:&dir),dir.boolValue else { return nil }
            return c.folder
        }
    }
    func reader() throws -> Reader { try Reader(root + "/thread_history_1.sqlite") }
    func status(_ db:Reader,_ id:String) throws -> String {
        try db.rows("SELECT status FROM thread_turns WHERE thread_id=? ORDER BY rollout_ordinal DESC LIMIT 1",[id]).first?.first ?? ""
    }
    func page(_ id:String, before:Int64) throws -> Object {
        let db = try reader()
        let rows = try db.rows("""
            SELECT rollout_ordinal,created_at_ms,item_type,
            CASE WHEN item_type='imageGeneration' THEN '{}' ELSE item_json END FROM thread_items
            WHERE thread_id=? AND rollout_ordinal<? AND item_type IN ('userMessage','agentMessage','imageGeneration') AND (item_type!='imageGeneration' OR json_extract(item_json,'$.status')='completed')
            ORDER BY rollout_ordinal DESC LIMIT 61
            """,[id,String(before)])
        let messages:[Object] = rows.prefix(60).reversed().compactMap { row in
            guard let obj = try? JSONSerialization.jsonObject(with:Data(row[3].utf8)) as? Object else {return nil}
            let user = row[2] == "userMessage"
            let count = user ? Self.images(obj).count : (row[2]=="imageGeneration" ? 1 : 0)
            let body = user ? Self.input(obj) : (obj["text"] as? String ?? "")
            return ["key":row[0],"time":Int64(row[1]) ?? 0,"role":user ? "user" : "agent",
                    "images":count,"text":body.isEmpty && count==0 ? "（非文字消息）" : body,
                    "note":obj["phase"] as? String == "commentary"]
        }
        return ["status":try status(db,id),"more":rows.count>60,"messages":messages]
    }
    static func input(_ obj:Object) -> String {
        let text=(obj["content"] as? [Object] ?? []).compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator:"\n")
        if !images(obj).isEmpty,normalized(text).hasPrefix("# Files mentioned by the user:"),
           let range=text.range(of:"# My request:") {return normalized(String(text[range.upperBound...]))}
        return text
    }
    func userCursor(_ db:Reader,_ id:String) throws -> Int64 {
        let row = try db.rows("""
            SELECT rollout_ordinal FROM thread_items WHERE thread_id=? AND item_type='userMessage'
            ORDER BY rollout_ordinal DESC LIMIT 1
            """,[id])
        return Int64(row.first?.first ?? "") ?? -1
    }
    // Only an event after this request's cursor can confirm delivery.
    func matchingUser(_ db:Reader,_ id:String,after:Int64,hash:String,imageCount:Int=0,clientID:String?=nil) throws -> String? {
        let rows = try db.rows("""
            SELECT rollout_ordinal,item_json FROM thread_items
            WHERE thread_id=? AND item_type='userMessage' AND rollout_ordinal>?
            ORDER BY rollout_ordinal ASC LIMIT 20
            """,[id,String(after)])
        for row in rows {
            if let obj = try? JSONSerialization.jsonObject(with:Data(row[1].utf8)) as? Object,
               clientID == nil || obj["clientId"] as? String == clientID,
               Self.images(obj).count==imageCount,digest(normalized(Self.input(obj))) == hash {return row[0]}
        }
        return nil
    }
}
