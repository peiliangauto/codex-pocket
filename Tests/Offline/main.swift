import Foundation
let home=CommandLine.arguments[1]
let history=History(root:home+"/.codex")
func submit(_ id:String, photo:Bool) throws -> String {
    let client=try LocalCodex(home:home)
    defer {client.close()}
    let nonce=UUID().uuidString
    let png=Data(base64Encoded:"iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=")!
    let photos=photo ? [Photo(png:png,width:1,height:1)] : []
    let result=try LocalQueue.submit(id:id,folder:home,text:"测试，+&\n第二行",photos:photos,nonce:nonce,rpc:client.call,allowed:{true},progress:{print($0)})
    guard result.turn != nil else {throw Failure(result.message)}
    print(result.message)
    for _ in 0..<30 {
        if let key=try? history.matchingUser(history.reader(),result.thread,after:-1,hash:digest("测试，+&\n第二行"),imageCount:photos.count,clientID:nonce) {
            print("PASS local queue exact nonce",key)
            Thread.sleep(forTimeInterval:0.6)
            return result.thread
        }
        Thread.sleep(forTimeInterval:0.1)
    }
    throw Failure("missing receipt")
}
do {
 let id=try submit("new",photo:false)
 Thread.sleep(forTimeInterval:0.3)
 let existing=try submit(id,photo:true)
 precondition(existing==id)
} catch { print("FAIL",error);exit(1) }
