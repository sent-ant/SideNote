import AppKit

let target = URL(fileURLWithPath: "build/AppIcon.iconset", isDirectory: true)
try FileManager.default.createDirectory(at:target, withIntermediateDirectories:true)

func ink(_ hex: Int, _ opacity: CGFloat = 1) -> NSColor {
    NSColor(srgbRed:CGFloat((hex >> 16) & 255)/255, green:CGFloat((hex >> 8) & 255)/255,
            blue:CGFloat(hex & 255)/255,alpha:opacity)
}
func polygon(_ points: [(Int,Int)]) -> NSBezierPath {
    let path=NSBezierPath()
    for (i,pt) in points.enumerated() {
        let p=NSPoint(x:pt.0,y:pt.1)
        if i == 0 { path.move(to:p) } else { path.line(to:p) }
    }
    path.close()
    path.lineJoinStyle = .round
    return path
}
func render(_ pixels: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes:nil, pixelsWide:pixels, pixelsHigh:pixels,bitsPerSample:8,
        samplesPerPixel:4,hasAlpha:true,isPlanar:false,colorSpaceName:.deviceRGB,bytesPerRow:0,bitsPerPixel:0)!
    let graphics = NSGraphicsContext(bitmapImageRep:rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = graphics
    let cg = graphics.cgContext
    let scale=CGFloat(pixels)/1024
    cg.scaleBy(x:scale,y:scale)
    cg.translateBy(x:0,y:1024)
    cg.scaleBy(x:1,y:-1)
    let square=NSBezierPath(roundedRect:NSRect(x:100,y:100,width:824,height:824),xRadius:183,yRadius:183)
    cg.saveGState()
    cg.setShadow(offset:CGSize(width:0,height:-10*scale),blur:24*scale,color:ink(0x392402,0.35).cgColor)
    ink(0xe69417).setFill(); square.fill()
    cg.restoreGState()
    NSGradient(colors:[ink(0xffedaa),ink(0xffd34f),ink(0xf8b330)])!.draw(in:square, angle:90)
    ink(0xfff8ce,0.78).setStroke()
    square.lineWidth=5; square.stroke()
    let trail = NSBezierPath()
    trail.move(to:NSPoint(x:144,y:669))
    trail.curve(to:NSPoint(x:353,y:763),controlPoint1:NSPoint(x:191,y:760),controlPoint2:NSPoint(x:333,y:858))
    trail.curve(to:NSPoint(x:280,y:764),controlPoint1:NSPoint(x:378,y:649),controlPoint2:NSPoint(x:250,y:689))
    trail.curve(to:NSPoint(x:489,y:645),controlPoint1:NSPoint(x:330,y:865),controlPoint2:NSPoint(x:468,y:751))
    trail.lineWidth=21
    trail.lineCapStyle = .round
    trail.setLineDash([29,42],count:2,phase:0)
    ink(0xa66216,0.8).setStroke()
    trail.stroke()
    let a=(236,414),b=(790,239),c=(601,700),d=(496,570),e=(404,641),f=(393,491),g=(462,523)
    let outer=polygon([a,b,c,d,e,f])
    cg.saveGState()
    cg.setShadow(offset:CGSize(width:0,height:-22*scale),blur:26*scale,color:ink(0x954b05,0.44).cgColor)
    ink(0xffffff).setFill(); outer.fill()
    cg.restoreGState()
    for (pts,fill) in [([a,b,f],0xffffff),([f,b,g,e],0xffe3a1),([e,g,d],0xf7b339),([g,b,c],0xfffbee)] {
        let path = polygon(pts)
        ink(fill).setFill();path.fill()
        path.lineWidth=12; ink(0xa16020).setStroke();path.stroke()
    }
    outer.lineWidth=19;outer.stroke()
    cg.flush()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using:.png,properties:[:])!
}
for size in [16,32,128,256,512] {
    for scale in 1...2 {
        let filename="icon_\(size)x\(size)"+(scale==2 ? "@2x":"")+".png"
        try render(size*scale).write(to:target.appendingPathComponent(filename))
    }
}
