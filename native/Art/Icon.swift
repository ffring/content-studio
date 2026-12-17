import AppKit
let output=URL(fileURLWithPath:CommandLine.arguments[1])
try FileManager.default.createDirectory(at:output,withIntermediateDirectories:true)
func color(_ n:Int,_ a:CGFloat=1)->NSColor {
    NSColor(srgbRed:CGFloat(n>>16)/255,green:CGFloat((n>>8)&255)/255,blue:CGFloat(n&255)/255,alpha:a)
}
func draw(_ size:Int,_ name:String)throws {
    let bitmap=NSBitmapImageRep(bitmapDataPlanes:nil,pixelsWide:size,pixelsHigh:size,bitsPerSample:8,samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    NSGraphicsContext.saveGraphicsState()
    let ctx=NSGraphicsContext(bitmapImageRep:bitmap)!
    NSGraphicsContext.current=ctx
    let s=CGFloat(size)/1024
    ctx.cgContext.scaleBy(x:s,y:s)
    func tile(_ x:CGFloat,_ y:CGFloat,_ w:CGFloat,_ h:CGFloat,_ corner:CGFloat,_ a:Int,_ b:Int,_ rotation:CGFloat) {
        NSGraphicsContext.saveGraphicsState()
        let center=CGPoint(x:x+w/2,y:y+h/2)
        ctx.cgContext.translateBy(x:center.x,y:center.y);ctx.cgContext.rotate(by:rotation)
        let rect=NSRect(x:-w/2,y:-h/2,width:w,height:h)
        let path=NSBezierPath(roundedRect:rect,xRadius:corner,yRadius:corner)
        NSGraphicsContext.saveGraphicsState()
        let sh=NSShadow();sh.shadowOffset=NSSize(width:0,height:-10*s);sh.shadowBlurRadius=30*s;sh.shadowColor=color(0x100825,0.52);sh.set()
        color(a).setFill();path.fill()
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting:color(a),ending:color(b))?.draw(in:path,angle:-58)
        color(0xffffff,0.24).setStroke();path.lineWidth=6;path.stroke()
        NSGraphicsContext.restoreGraphicsState()
    }
    tile(98,98,828,828,192,0x37344f,0x12121f,0)
    tile(236,412,476,334,75,0xffdd9b,0xff7d6a,0.20)
    tile(275,351,477,334,75,0xeaafff,0xb05cef,0.07)
    tile(279,255,495,350,79,0xa79dff,0x5953dc,-0.087)
    ctx.cgContext.translateBy(x:527,y:430);ctx.cgContext.rotate(by:-0.087)
    let tri=NSBezierPath();tri.move(to:CGPoint(x:-55,y:86))
    tri.curve(to:CGPoint(x:-32,y:100),controlPoint1:CGPoint(x:-55,y:101),controlPoint2:CGPoint(x:-45,y:107))
    tri.line(to:CGPoint(x:105,y:16))
    tri.curve(to:CGPoint(x:105,y:-16),controlPoint1:CGPoint(x:122,y:6),controlPoint2:CGPoint(x:122,y:-6))
    tri.line(to:CGPoint(x:-32,y:-100))
    tri.curve(to:CGPoint(x:-55,y:-86),controlPoint1:CGPoint(x:-45,y:-107),controlPoint2:CGPoint(x:-55,y:-101));tri.close()
    NSColor.white.setFill();tri.fill()
    NSGraphicsContext.restoreGraphicsState()
    try bitmap.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent(name))
}
for n in [16,32,128,256,512] {
    try draw(n,"icon_\(n)x\(n).png")
    try draw(n*2,"icon_\(n)x\(n)@2x.png")
}
