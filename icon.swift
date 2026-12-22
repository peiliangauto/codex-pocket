import Cocoa
let dir=".build/Pocket.iconset"
try FileManager.default.createDirectory(atPath:dir,withIntermediateDirectories:true)
for size in [16,32,128,256,512] {
    for scale in [1,2] {
        let n=size*scale
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
        let ctx=NSGraphicsContext.current!.cgContext
        ctx.scaleBy(x:CGFloat(n)/1024,y:CGFloat(n)/1024)
        let green=NSColor(srgbRed:0.06,green:0.39,blue:0.32,alpha:1)
        ctx.setShadow(offset:CGSize(width:0,height:-10),blur:20,color:NSColor.black.withAlphaComponent(0.26).cgColor)
        green.setFill()
        NSBezierPath(roundedRect:NSRect(x:85,y:85,width:854,height:854),xRadius:194,yRadius:194).fill()
        ctx.setShadow(offset:.zero,blur:0,color:nil)
        NSColor(srgbRed:0.75,green:0.97,blue:0.80,alpha:1).setFill()
        let pocket=NSBezierPath()
        pocket.move(to:.init(x:254,y:750));pocket.line(to:.init(x:770,y:750));pocket.line(to:.init(x:770,y:480))
        pocket.curve(to:.init(x:512,y:220),controlPoint1:.init(x:770,y:340),controlPoint2:.init(x:650,y:260))
        pocket.curve(to:.init(x:254,y:480),controlPoint1:.init(x:374,y:260),controlPoint2:.init(x:254,y:340));pocket.close();pocket.fill()
        green.setStroke()
        let arrow=NSBezierPath()
        arrow.lineJoinStyle = .round;arrow.lineCapStyle = .round;arrow.lineWidth=54
        arrow.move(to:.init(x:390,y:620));arrow.line(to:.init(x:481,y:529));arrow.line(to:.init(x:390,y:438))
        arrow.move(to:.init(x:548,y:438));arrow.line(to:.init(x:644,y:438));arrow.stroke()
        let filename="icon_\(size)x\(size)"+(scale==2 ? "@2x" : "")+".png"
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:dir+"/"+filename))
        NSGraphicsContext.current=nil
    }
}
