// 產生應用程式圖示：swift tools/icon.swift <輸出.iconset>。全部用程式畫，沒有外部素材。
// 圖案：風扇葉片，外圈是由冷到熱的溫度弧。小尺寸弧線加粗、葉片減少細節。
import AppKit

func color(_ h: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a) }
func mix(_ a: Int, _ b: Int, _ t: CGFloat) -> CGColor {
    func ch(_ s: Int) -> CGFloat { (CGFloat(a >> s & 255) * (1 - t) + CGFloat(b >> s & 255) * t) / 255 }
    return CGColor(srgbRed: ch(16), green: ch(8), blue: ch(0), alpha: 1)
}
func draw(_ c: CGContext, small: Bool, k: CGFloat) {        // k＝實際像素比例，陰影不會自動跟著縮放
    let plate = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState(); c.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 24 * k, color: color(0, 0.35)); c.addPath(plate); c.setFillColor(color(0xDDE6EE)); c.fillPath(); c.restoreGState()
    c.saveGState(); c.addPath(plate); c.clip()
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [color(0xFFFFFF), color(0xCFDBE6)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(g, start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    c.restoreGState()

    // 溫度弧：左下 → 上 → 右下，藍 → 黃 → 紅
    let mid = CGPoint(x: 512, y: 512), R: CGFloat = small ? 326 : 330, n = 120
    let from = CGFloat.pi * 1.25, sweep = CGFloat.pi * 1.5
    c.setLineWidth(small ? 72 : 46)
    func tint(_ t: CGFloat) -> CGColor { t < 0.5 ? mix(0x2D9CDB, 0xF6B73C, t * 2) : mix(0xF6B73C, 0xEB4B3F, t * 2 - 1) }
    for i in 0..<n {
        let t = CGFloat(i) / CGFloat(n), a = from - sweep * t
        c.setStrokeColor(tint(t)); c.setLineCap(i == 0 || i == n - 1 ? .round : .butt)
        c.addArc(center: mid, radius: R, startAngle: a, endAngle: a - sweep / CGFloat(n) - (i == n - 1 ? 0 : 0.01), clockwise: true); c.strokePath()
    }
    // 葉片：每片前緣外彎、後緣內收，看得出轉動方向
    let blades = small ? 4 : 5, L: CGFloat = small ? 252 : 262
    c.setFillColor(color(0x1F3A57))
    for i in 0..<blades {
        c.saveGState(); c.translateBy(x: mid.x, y: mid.y); c.rotate(by: CGFloat(i) * 2 * .pi / CGFloat(blades))
        c.move(to: CGPoint(x: -20, y: 30))
        c.addCurve(to: CGPoint(x: -36, y: L), control1: CGPoint(x: -96, y: L * 0.42), control2: CGPoint(x: -92, y: L * 0.82))
        c.addCurve(to: CGPoint(x: 134, y: L * 0.76), control1: CGPoint(x: 30, y: L * 1.05), control2: CGPoint(x: 100, y: L * 0.96))
        c.addCurve(to: CGPoint(x: 34, y: 20), control1: CGPoint(x: 150, y: L * 0.60), control2: CGPoint(x: 46, y: L * 0.48))
        c.closePath(); c.fillPath(); c.restoreGState()
    }
    let hub: CGFloat = small ? 74 : 66
    c.setFillColor(color(0xE9F0F6)); c.fillEllipse(in: CGRect(x: mid.x - hub, y: mid.y - hub, width: hub * 2, height: hub * 2))
    c.setFillColor(color(0x1F3A57)); c.fillEllipse(in: CGRect(x: mid.x - hub * 0.58, y: mid.y - hub * 0.58, width: hub * 1.16, height: hub * 1.16))
}

let out = CommandLine.arguments[1]
try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
for pt in [16, 32, 128, 256, 512] { for k in [1, 2] {
    let px = pt * k
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    draw(c, small: px <= 64, k: CGFloat(px) / 1024)
    let r = NSBitmapImageRep(cgImage: c.makeImage()!)
    try r.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(out)/icon_\(pt)x\(pt)\(k == 2 ? "@2x" : "").png"))
} }
