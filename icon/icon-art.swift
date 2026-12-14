import AppKit

// Flow Better icon options, in the Pace / Edit Better family: navy squircle, one glowing gold element, white/gray bars.
let N: CGFloat = 1024
let gold = CGColor(red: 0.988, green: 0.737, blue: 0.016, alpha: 1)
func gray(_ w: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(gray: w, alpha: a) }
let navyTop = CGColor(red: 0.07, green: 0.12, blue: 0.24, alpha: 1)
let navyBottom = CGColor(red: 0.01, green: 0.02, blue: 0.06, alpha: 1)

func squircle(_ ctx: CGContext) -> CGPath {
    let r = CGRect(x: 100, y: 100, width: 824, height: 824)
    let path = CGPath(roundedRect: r, cornerWidth: 186, cornerHeight: 186, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: gray(0, 0.45))
    ctx.addPath(path); ctx.setFillColor(navyBottom); ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState(); ctx.addPath(path); ctx.clip()
    let g = CGGradient(colorsSpace: nil, colors: [navyTop, navyBottom] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])
    ctx.restoreGState()
    return path
}

func bar(_ ctx: CGContext, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: CGColor, glow: CGFloat = 0) {
    ctx.saveGState()
    if glow > 0 { ctx.setShadow(offset: .zero, blur: glow, color: c) }
    ctx.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(w, h)/2, cornerHeight: min(w, h)/2, transform: nil))
    ctx.setFillColor(c); ctx.fillPath()
    ctx.restoreGState()
}

/// Gold text cursor (I-beam) with a glow.
func cursor(_ ctx: CGContext, x: CGFloat, y: CGFloat, h: CGFloat, w: CGFloat = 16) {
    bar(ctx, x, y, w, h, gold, glow: 22)
}

func wave(_ ctx: CGContext, x: CGFloat, cy: CGFloat, heights: [CGFloat], step: CGFloat = 46, w: CGFloat = 26) {
    for (i, h) in heights.enumerated() { bar(ctx, x + CGFloat(i) * step, cy - h / 2, w, h, gold, glow: 14) }
}

// A: "The Box". Your voice (gold wave) dropping into the little box at the bottom of the screen.
func optionA(_ ctx: CGContext) {
    let clip = squircle(ctx); ctx.saveGState(); ctx.addPath(clip); ctx.clip()
    wave(ctx, x: 512 - 3 * 50 - 13, cy: 640, heights: [70, 150, 250, 330, 230, 140, 70], step: 50)
    let box = CGPath(roundedRect: CGRect(x: 196, y: 228, width: 632, height: 150), cornerWidth: 40, cornerHeight: 40, transform: nil)
    ctx.addPath(box); ctx.setFillColor(gray(1, 0.10)); ctx.fillPath()
    ctx.addPath(box); ctx.setStrokeColor(gray(1, 0.45)); ctx.setLineWidth(6); ctx.strokePath()
    bar(ctx, 250, 284, 210, 40, gray(1, 0.55))
    bar(ctx, 478, 284, 170, 40, gray(1, 1))
    cursor(ctx, x: 672, y: 258, h: 92)
    ctx.restoreGState()
}

// B: "The Bubble". A speech bubble that's already typing, gold cursor at the end of the line.
func optionB(_ ctx: CGContext) {
    let clip = squircle(ctx); ctx.saveGState(); ctx.addPath(clip); ctx.clip()
    // One outline: rounded box with a tail at the lower left.
    let L: CGFloat = 210, R: CGFloat = 814, B: CGFloat = 330, T: CGFloat = 760, r: CGFloat = 90
    let p = CGMutablePath()
    p.move(to: CGPoint(x: L + r, y: T))
    p.addArc(tangent1End: CGPoint(x: R, y: T), tangent2End: CGPoint(x: R, y: B), radius: r)
    p.addArc(tangent1End: CGPoint(x: R, y: B), tangent2End: CGPoint(x: L, y: B), radius: r)
    p.addLine(to: CGPoint(x: 400, y: B))
    p.addLine(to: CGPoint(x: 268, y: 220))
    p.addLine(to: CGPoint(x: 300, y: B))
    p.addArc(tangent1End: CGPoint(x: L, y: B), tangent2End: CGPoint(x: L, y: T), radius: r)
    p.addArc(tangent1End: CGPoint(x: L, y: T), tangent2End: CGPoint(x: R, y: T), radius: r)
    p.closeSubpath()
    ctx.addPath(p); ctx.setFillColor(gray(1, 0.10)); ctx.fillPath()
    ctx.addPath(p); ctx.setStrokeColor(gray(1, 0.5)); ctx.setLineWidth(6); ctx.setLineJoin(.round); ctx.strokePath()
    bar(ctx, 290, 630, 420, 44, gray(1, 0.4))
    bar(ctx, 290, 540, 330, 48, gray(1, 1))
    cursor(ctx, x: 642, y: 512, h: 104)
    ctx.restoreGState()
}

// C: "The Stream". Sound on the left turns into a line of words on the right, typed out to a gold cursor.
func optionC(_ ctx: CGContext) {
    let clip = squircle(ctx); ctx.saveGState(); ctx.addPath(clip); ctx.clip()
    wave(ctx, x: 168, cy: 512, heights: [120, 260, 380, 300, 190, 110, 60], step: 40, w: 22)
    for (i, a) in [0.85, 0.6, 0.38].enumerated() { bar(ctx, 450 + CGFloat(i) * 30, 499, 22, 26, gray(1, CGFloat(a))) }
    bar(ctx, 556, 490, 96, 44, gray(1, 1))
    bar(ctx, 666, 490, 100, 44, gray(1, 1))
    cursor(ctx, x: 784, y: 460, h: 104)
    ctx.restoreGState()
}

func image(_ f: (CGContext) -> Void) -> CGImage {
    let ctx = CGContext(data: nil, width: Int(N), height: Int(N), bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    f(ctx); return ctx.makeImage()!
}
func save(_ img: CGImage, _ path: String) {
    try! NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

let dir = CommandLine.arguments[1]
let imgs = [image(optionA), image(optionB), image(optionC)]
for (i, img) in imgs.enumerated() { save(img, "\(dir)/icon\(["A", "B", "C"][i]).png") }
// Side-by-side sheet with Pace and Edit Better for comparison, if their PNGs are passed.
let extras = CommandLine.arguments.dropFirst(2).compactMap { NSImage(contentsOfFile: $0)?.cgImage(forProposedRect: nil, context: nil, hints: nil) }
let all = imgs + extras
let tile: CGFloat = 360, gap: CGFloat = 30
let sheet = CGContext(data: nil, width: Int(CGFloat(all.count) * (tile + gap) + gap), height: Int(tile + 2 * gap), bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
sheet.setFillColor(gray(0.93)); sheet.fill(CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height))
sheet.interpolationQuality = .high
for (i, img) in all.enumerated() { sheet.draw(img, in: CGRect(x: gap + CGFloat(i) * (tile + gap), y: gap, width: tile, height: tile)) }
save(sheet.makeImage()!, "\(dir)/sheet.png")
