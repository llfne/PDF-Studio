// Run from repository root. Use --mobile for the full-bleed iOS asset.
import AppKit
func color(_ hex: Int) -> NSColor {
    NSColor(srgbRed: Double(hex >> 16) / 255, green: Double(hex >> 8 & 255) / 255,
            blue: Double(hex & 255) / 255, alpha: 1)
}
func box(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ r: Double) -> NSBezierPath {
    NSBezierPath(roundedRect: NSRect(x:x,y:y,width:w,height:h), xRadius:r, yRadius:r)
}
func paint(_ context: CGContext, _ mobile: Bool) {
    let bg = box(91,91,842,842,mobile ? 0:191)
    if mobile { context.scaleBy(x:1024/842.0,y:1024/842.0); context.translateBy(x:-91,y:-91) }
    else {
        context.saveGState()
        context.setShadow(offset: CGSize(width:0,height:-12),blur:24,color:color(0x10203b).withAlphaComponent(0.3).cgColor)
        color(0x2045b0).setFill();bg.fill()
        context.restoreGState()
    }
    NSGradient(colors:[color(0x469bff),color(0x2557ed),color(0x132b87)])!.draw(in:bg,angle:-71)
    context.saveGState()
    context.setShadow(offset:CGSize(width:0,height:-15),blur:35,color:color(0x0c2878).withAlphaComponent(0.44).cgColor)
    let page = box(241,220,532,584,62)
    NSColor.white.setFill();page.fill()
    context.restoreGState()
    page.addClip()
    color(0xff753c).setFill()
    NSBezierPath(ovalIn:NSRect(x:422,y:523,width:166,height:166)).fill()
    func ridge(_ hex:Int,_ x:Double,_ y:Double, _ end:Double, _ bottom:Double) {
        let p = NSBezierPath()
        p.move(to:NSPoint(x:200,y:y-88))
        p.curve(to:NSPoint(x:x,y:y),controlPoint1:NSPoint(x:x-110,y:y-90),controlPoint2:NSPoint(x:x-82,y:y))
        p.curve(to:NSPoint(x:700,y:end),controlPoint1:NSPoint(x:x+96,y:y),controlPoint2:NSPoint(x:605,y:end-12))
        p.line(to:NSPoint(x:700,y:bottom));p.line(to:NSPoint(x:200,y:bottom));p.close()
        color(hex).setFill();p.fill()
    }
    context.saveGState()
    context.clip(to:CGRect(x:200,y:200,width:445,height:600))
    ridge(0x96dafa,346,538,435,200)
    ridge(0x3c95ed,520,462,403,200)
    ridge(0x1f52d5,299,399,292,200)
    ridge(0x162b86,543,331,275,200)
    context.restoreGState()
    color(0x244ed1).setFill()
    NSRect(x:631,y:219,width:29,height:590).fill()
    for y in stride(from: 377, through: 688, by: 76) {
        color(0x97b4ff).setFill()
        box(684,Double(y),65,21,10).fill()
    }
}
let mobile = CommandLine.arguments.contains("--mobile")
if !mobile { try FileManager.default.createDirectory(atPath:"build/Studio.iconset",withIntermediateDirectories:true) }
for pt in (mobile ? [512] : [16,32,128,256,512]) {
    for scale in (mobile ? [2] : [1,2]) {
        let n=pt*scale
        let rep=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:n,pixelsHigh:n,bitsPerSample:8,samplesPerPixel:mobile ? 3 : 4,hasAlpha:!mobile,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:32)!
        NSGraphicsContext.current=NSGraphicsContext(bitmapImageRep:rep)
        let c=NSGraphicsContext.current!.cgContext
        c.scaleBy(x:Double(n)/1024,y:Double(n)/1024);paint(c,mobile)
        NSGraphicsContext.current=nil
        let out=mobile ? "Mobile/Studio/Assets.xcassets/AppIcon.appiconset/Studio.png" : "build/Studio.iconset/icon_\(pt)x\(pt)\(scale==2 ? "@2x":"").png"
        try rep.representation(using:.png,properties:[:])!.write(to:URL(fileURLWithPath:out))
    }
}
