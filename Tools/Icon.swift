import AppKit

let out = URL(fileURLWithPath: CommandLine.arguments[1])

// Work in a 1024-point, bottom-up coordinate space. Shadow dimensions are in device pixels.
private func color(_ rgb: Int, _ alpha: CGFloat = 1) -> NSColor {
    NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
            blue: CGFloat(rgb & 255) / 255, alpha: alpha)
}
private func plate(_ w: CGFloat, _ h: CGFloat, _ radius: CGFloat) -> NSBezierPath {
    NSBezierPath(roundedRect: CGRect(x: -w/2, y: -h/2, width: w, height: h),
                 xRadius: radius, yRadius: radius)
}
private func polygon(_ points: [(CGFloat, CGFloat)]) -> NSBezierPath {
    let p = NSBezierPath()
    for (i, xy) in points.enumerated() {
        let pt = CGPoint(x: xy.0, y: xy.1)
        if i == 0 { p.move(to: pt) } else { p.line(to: pt) }
    }
    p.close()
    return p
}
private extension NSBezierPath {
    func paint(_ rgb: Int, _ alpha: CGFloat = 1) {
        color(rgb, alpha).setFill()
        fill()
    }
    func shade(_ tones: [Int], _ angle: CGFloat = -72) {
        NSGradient(colors: tones.map { color($0) })!.draw(in: self, angle: angle)
    }
    func line(_ rgb: Int, _ width: CGFloat) {
        lineWidth = width
        lineJoinStyle = .round
        color(rgb).setStroke()
        stroke()
    }
}

private let bronze = [0x9c551f, 0xffda84, 0xfff5c4, 0xd3984d, 0x7d3c1b, 0xf6be65, 0x80401a]
private let oldGold = [0xffe7a0, 0xc97a35, 0x552514, 0xefa947]

private func almond(_ w: CGFloat, _ h: CGFloat) -> NSBezierPath {
    let p = NSBezierPath()
    p.move(to: CGPoint(x: -w, y: 0))
    for sign: CGFloat in [1,-1] {
        p.curve(to: CGPoint(x: sign*w, y: 0), controlPoint1: CGPoint(x: -sign*w*0.3, y: sign*h),
                controlPoint2: CGPoint(x: sign*w*0.3, y: sign*h))
    }
    p.close()
    return p
}

private func drawEye(_ cg: CGContext, detail: Bool) {
    let lid = almond(192, 167)
    lid.line(0x150b21, 17)
    lid.shade(bronze)
    almond(172, 148).paint(0x360d0e)
    let globe = almond(155, 129)
    cg.saveGState()
    globe.addClip()
    globe.shade([0x411011, 0xeb430e, 0xffbd25, 0xee4803, 0x570e12], -5)
    let iris = plate(188, 200, 94)
    iris.shade([0xf44309, 0xffca20, 0xfff894, 0xff8100], -90)
    if detail {
        iris.line(0x982000, 4)
        cg.saveGState()
        for i in 0..<52 {
            cg.rotate(by: .pi / 26)
            polygon([(-4,94), (0, i.isMultiple(of: 2) ? 57 : 72), (3,94)]).paint(0xdf3900, 0.42)
        }
        cg.restoreGState()
    }
    cg.rotate(by: .pi / 2)
    let pupil = almond(96, detail ? 45 : 63)
    pupil.line(0xfff599, 10)
    pupil.shade([0x351323,0x080415,0x220918])
    cg.restoreGState()
    if detail {
        NSBezierPath(ovalIn: CGRect(x: -56, y: 24, width: 39, height: 39)).paint(0xfffdde, 0.94)
        NSBezierPath(ovalIn: CGRect(x: -65, y: 5, width: 13, height: 13)).paint(0xffffff)
    }
}

// Repeated above and below the watching eye. The tiny cuts disappear at Dock sizes.
private func drawCrest(_ cg: CGContext, detail: Bool) {
    for _ in 0..<2 {
        polygon([(-145,213), (0,158), (145,213), (0,114)]).shade(oldGold, 20)
        let socket = polygon([(0,250), (47,186), (0,118), (-47,186)])
        socket.line(0x230f21, 9)
        socket.shade(bronze)
        polygon([(0,232), (31,186), (0,139), (-31,186)]).shade([0xffeaff, 0xcf77ff, 0x681fc0, 0xb889ff])
        if detail {
            polygon([(0,232), (31,186), (0,139), (7,187)]).paint(0x420377, 0.54)
            polygon([(-31,186), (0,232), (7,187)]).paint(0xffeaff, 0.58)
        }
        cg.rotate(by: .pi)
    }
}

private func draw(_ n: Int) -> Data {
    let bmp = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    let ctx = NSGraphicsContext(bitmapImageRep: bmp)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    let s = CGFloat(n)/1024
    let detail = n >= 128
    cg.scaleBy(x:s, y:s)
    cg.translateBy(x:512, y:512)
    func shadow(_ path: NSBezierPath, _ depth: CGFloat, _ blur: CGFloat) {
        cg.saveGState()
        cg.setShadow(offset: CGSize(width:0, height:-depth*s), blur:blur*s, color:color(0x06020d,0.68).cgColor)
        path.paint(0x120f20)
        cg.restoreGState()
    }
    let base = plate(858,858,196)
    shadow(base,9,16)
    base.shade([0x7c7397,0x383051,0x241d36,0x0e0b17,0x292139])
    plate(846,846,190).shade([0x3f395f,0x231b39,0x0a0a18], -76)
    if detail {
        plate(804,804,172).line(0x100e1c, 8)
        plate(804,804,172).shade([0xcf985e,0x795040,0x342339,0xbb7736,0x472636], -41)
        plate(794,794,167).shade([0x241e38,0x100d22,0x201931])
    }
    for front in [false,true] {
        cg.saveGState()
        cg.translateBy(x: front ? 94 : -104, y: front ? -14 : 24)
        cg.rotate(by: (front ? -11 : 17) * .pi/180)
        let rim = plate(426,586,43)
        shadow(rim,19,24)
        rim.line(0x160b16,9)
        rim.shade(bronze)
        if detail {
            plate(403,563,32).shade(oldGold, 116)
            plate(387,547,26).shade(bronze)
        }
        let inset = plate(detail ? 369 : 352,detail ? 529 : 512,22)
        inset.shade(front ? [0x614483,0x241241,0x4f2690,0x160e2c,0x473066] :
                            [0xb06fbf,0x673d91,0x351e54,0x7b42aa])
        if detail {
            inset.line(0x3a1b16, 5)
            plate(343,503,17).line(0xbe8849, 4)
            for i in 0..<4 {
                polygon([(-172,174), (-172,249), (-97,249), (-134,234), (-158,211)]).shade(bronze)
                cg.scaleBy(x:-1,y:1)
                if i % 2 == 1 { cg.scaleBy(x: 1,y:-1) }
            }
        }
        if n >= 64 { drawCrest(cg,detail:detail) }
        if front {
            if !detail { cg.scaleBy(x:1.08,y:1.28) }
            drawEye(cg,detail:detail)
        }
        cg.restoreGState()
    }
    NSGraphicsContext.restoreGraphicsState()
    return bmp.representation(using:.png,properties:[:])!
}
for n in [16,32,128,256,512] {
    for s in [1,2] {
        try draw(n*s).write(to:out.appendingPathComponent("icon_\(n)x\(n)"+(s==2 ? "@2x" : "")+".png"))
    }
}
