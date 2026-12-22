import Foundation
import ImageIO
import UniformTypeIdentifiers

struct Photo {
    let png:Data
    let width:Int,height:Int
    static let invalid=Failure("图片无法读取或过大，请重新选图。",400)
    static let missing=Failure("图片未保存在本机，或临时附件已过期。",404)
    static func source(_ data:Data) throws -> (CGImageSource,Int,Int) {
        guard !data.isEmpty,data.count<=25*1024*1024,
              let src=CGImageSourceCreateWithData(data as CFData,nil),
              let type=CGImageSourceGetType(src) as String?,
              ["public.jpeg","public.png","public.heic","org.webmproject.webp","com.compuserve.gif"].contains(type),
              let props=CGImageSourceCopyPropertiesAtIndex(src,0,nil) as? [CFString:Any],
              let w=props[kCGImagePropertyPixelWidth] as? Int,let h=props[kCGImagePropertyPixelHeight] as? Int,
              w>0,h>0,w<=16000,h<=16000,w*h<=50_000_000 else {throw invalid}
        return (src,w,h)
    }
    static func raster(_ src:CGImageSource,max:Int) throws -> (Data,Int,Int) {
        let opts:[CFString:Any]=[kCGImageSourceCreateThumbnailFromImageAlways:true,
            kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:max]
        let result=NSMutableData()
        guard let cg=CGImageSourceCreateThumbnailAtIndex(src,0,opts as CFDictionary),
              let out=CGImageDestinationCreateWithData(result,UTType.png.identifier as CFString,1,nil) else {throw invalid}
        CGImageDestinationAddImage(out,cg,nil)
        guard CGImageDestinationFinalize(out) else {throw invalid}
        return (result as Data,cg.width,cg.height)
    }
    static func uploads(_ raw:Any?) throws -> [Photo] {
        guard let raw=raw else {return []}
        guard let list=raw as? [String],list.count<=4 else {throw Failure("一次最多发送 4 张图片。")}
        return try list.map { str in
            guard str.utf8.count<=2_100_000,let bytes=Data(base64Encoded:str) else {throw invalid}
            let (src,w,h)=try source(bytes)
            guard w<=1920,h<=1920 else {throw invalid}
            let (png,width,height)=try raster(src,max:max(w,h))
            return Photo(png:png,width:width,height:height)
        }
    }
    static func clipboardFile(_ url:URL) -> Bool {
        let name=url.deletingPathExtension().lastPathComponent
        return name.hasPrefix("codex-clipboard-") && UUID(uuidString:String(name.dropFirst(16))) != nil
            && ["png","jpg","jpeg"].contains(url.pathExtension.lowercased())
    }
    // Only resolve a structured localImage from this message. Never interpret
    // paths supplied in a browser request, a prompt or Markdown as file access.
    static func local(_ path:String) throws -> Data {
        let url=URL(fileURLWithPath:path).standardizedFileURL
        let parent=url.deletingLastPathComponent().resolvingSymlinksInPath().path
        let tmp=FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path
        let attachments=URL(fileURLWithPath:NSHomeDirectory()+"/.codex/attachments").resolvingSymlinksInPath().path
        guard (parent==tmp && clipboardFile(url)) || parent.hasPrefix(attachments+"/") || parent==attachments else {throw missing}
        let fd=open(url.path,O_RDONLY|O_NOFOLLOW|O_NONBLOCK)
        guard fd>=0 else {throw missing}
        let file=FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        defer {try? file.close()}
        var st=stat()
        guard fstat(fd,&st)==0,(st.st_mode & S_IFMT)==S_IFREG,st.st_size<=25*1024*1024,
              let data=try file.read(upToCount:25*1024*1024) else {throw missing}
        return data
    }
}

extension History {
    static func images(_ obj:Object) -> [Object] {
        (obj["content"] as? [Object] ?? []).filter {
            let kind=$0["type"] as? String
            return kind=="localImage" || kind=="image"
        }
    }
    func image(_ id:String,key:String,index:Int,large:Bool) throws -> Object {
        guard Int64(key) != nil,index>=0 else {throw Photo.missing}
        let db=try reader()
        guard let row=try db.rows("""
            SELECT item_type,item_json FROM thread_items
            WHERE thread_id=? AND rollout_ordinal=? AND item_type IN ('userMessage','imageGeneration')
            """,[id,key]).first,let item=try JSONSerialization.jsonObject(with:Data(row[1].utf8)) as? Object else {throw Photo.missing}
        let data:Data
        if row[0]=="imageGeneration" {
            guard index==0,let b64=item["result"] as? String,let raw=Data(base64Encoded:b64) else {throw Photo.missing}
            data=raw
        } else {
            let photos=Self.images(item)
            guard index<photos.count else {throw Photo.missing}
            let photo=photos[index]
            if photo["type"] as? String=="localImage",let path=photo["path"] as? String {
                data=try Photo.local(path)
            } else if let url=photo["url"] as? String,url.hasPrefix("data:image/"),
                      let i=url.range(of:";base64,"),let raw=Data(base64Encoded:String(url[i.upperBound...])) {
                data=raw
            } else {throw Photo.missing}
        }
        let (src,w,h)=try Photo.source(data)
        let (png,_,_)=try Photo.raster(src,max:min(large ? 2560:480,max(w,h)))
        return ["src":"data:image/png;base64,"+png.base64EncodedString()]
    }
}
