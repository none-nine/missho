// Missho:M のアイコンを作る。アプリのアイコンは images/ の巻物の絵から、メニューバーの分はここで描く。形か色を変えたときだけ動かし、できたものは Resources/ に入れてコミットする。
//   swiftc mac/Tools/make_icons.swift -o /tmp/make_icons && /tmp/make_icons images mac/Resources
//   /tmp/make_icons images 出力.png 見本 色 …   （色の見本を並べた1枚を作る）
import AppKit

let arguments = CommandLine.arguments
let images = arguments[1], output = arguments[2]
/// アプリのアイコンの背景。スマホのアイコンと同じ紺
let background = "1F2D4D"

func canvas(_ width: Int, _ height: Int, _ draw: () -> Void) -> NSBitmapImageRep {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8,
                                 samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                 bytesPerRow: 0, bitsPerPixel: 0)!
    let old = NSGraphicsContext.current
    let context = NSGraphicsContext(bitmapImageRep: image)!
    context.imageInterpolation = .high
    NSGraphicsContext.current = context
    draw()
    NSGraphicsContext.current = old
    return image
}

func save(_ image: NSBitmapImageRep, _ path: String) {
    try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}

/// 1枚に並んだ絵から、範囲の中の色のある部分だけを切り出す（左上が原点）
func cut(_ image: CGImage, _ xs: Range<Int>, _ ys: Range<Int>) -> NSImage {
    let pixels = NSBitmapImageRep(cgImage: image)
    var (left, top, right, bottom) = (Int.max, Int.max, 0, 0)
    for y in ys { for x in xs where pixels.colorAt(x: x, y: y)!.alphaComponent > 0.1 {
        (left, top, right, bottom) = (min(left, x), min(top, y), max(right, x), max(bottom, y))
    } }
    let box = CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    return NSImage(cgImage: image.cropping(to: box)!, size: box.size)
}

/// メニューバー用の巻物（18 の升目に描く）。小さくても見分けられるよう、軸・紙・ひもだけにする。
/// オンは塗り、オフは線。mark を付けると左上に「！」を重ね、くっつかないようにまわりを抜く。
/// 黒と透明だけにし、白黒の切り替えは macOS に任せる
func menuIcon(_ pixels: Int, filled: Bool, mark: Bool) -> NSBitmapImageRep {
    func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ radius: Double) -> NSBezierPath {
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: width, height: height), xRadius: radius, yRadius: radius)
    }
    return canvas(pixels, pixels) {
        let grid = NSAffineTransform()
        grid.scale(by: Double(pixels) / 18)
        grid.concat()
        NSColor.black.set()

        NSGraphicsContext.saveGraphicsState()
        let turn = NSAffineTransform()
        turn.translateX(by: 9, yBy: 9)
        turn.rotate(byDegrees: 45)
        turn.concat()
        let length = 7.4, thick = 3.3, band = 2.7 // 紙の長さと太さの半分、ひもの幅
        if filled {
            box(-length, -thick, length * 2, thick * 2, 1.5).fill()
            for x in [-length - 2.8, length + 0.9] { box(x, -1.5, 1.9, 3, 0.7).fill() }
            for x in [-band / 2 - 1, band / 2] { NSRect(x: x, y: -6, width: 1, height: 12).fill(using: .clear) }
        } else {
            let paper = box(-length + 0.7, -thick + 0.7, length * 2 - 1.4, thick * 2 - 1.4, 1.2)
            paper.lineWidth = 1.4
            paper.stroke()
            for x in [-length - 2.2, length - 0.1] { box(x, -1.5, 2.3, 3, 0.7).fill() }
            NSRect(x: -band / 2, y: -thick, width: band, height: thick * 2).fill()
        }
        for x in [-2.1, 2.66] { // ひもの端
            let tail = NSBezierPath()
            tail.move(to: NSPoint(x: 0, y: -thick))
            tail.line(to: NSPoint(x: x, y: -thick - 3.4))
            tail.lineWidth = 2.3
            tail.lineCapStyle = .round
            tail.stroke()
        }
        NSGraphicsContext.restoreGraphicsState()

        guard mark else { return }
        let parts = [box(0.6, 11, 2.7, 6.8, 1.3), box(0.6, 7.3, 2.7, 2.7, 1.35)]
        NSGraphicsContext.current!.compositingOperation = .clear
        for part in parts {
            part.lineWidth = 2.4
            part.stroke()
        }
        NSGraphicsContext.current!.compositingOperation = .sourceOver
        for part in parts { part.fill() }
    }
}

func color(_ hex: String) -> NSColor {
    let value = Int(hex, radix: 16)!
    return NSColor(deviceRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
                   blue: CGFloat(value & 255) / 255, alpha: 1)
}

/// 巻物の線だけの絵。元の絵から、下に敷いた白い縁（stroke の付いた線）を外す
let scroll: NSImage = {
    let words = try! String(contentsOfFile: images + "/QR/巻物.svg", encoding: .utf8)
        .replacingOccurrences(of: "<path [^>]*stroke:white[^>]*/>", with: "", options: .regularExpression)
    let picture = NSImage(data: Data(words.utf8))!
    let page = canvas(1024, 1024) { picture.draw(in: NSRect(x: 0, y: 0, width: 1024, height: 1024)) }
    return cut(page.cgImage!, 0..<1024, 0..<1024)
}()

/// アプリのアイコン。1色の背景に白い巻物。余白と角の丸みは、macOS の標準の形（1024 のうち 824）に合わせる
func appIcon(_ pixels: Int, _ hex: String) -> NSBitmapImageRep {
    let size = CGFloat(pixels), unit = size / 1024
    let scale = 824 * 0.7 * unit / max(scroll.size.width, scroll.size.height) // 小さく出ても見分けられるよう、スマホより大きめ
    let (width, height) = (scroll.size.width * scale, scroll.size.height * scale)
    let white = canvas(pixels, pixels) {
        scroll.draw(in: NSRect(x: (size - width) / 2, y: (size - height) / 2, width: width, height: height))
        NSColor.white.set()
        NSRect(x: 0, y: 0, width: size, height: size).fill(using: .sourceIn)
    }
    return canvas(pixels, pixels) {
        color(hex).setFill()
        NSBezierPath(roundedRect: NSRect(x: 100 * unit, y: 100 * unit, width: 824 * unit, height: 824 * unit),
                     xRadius: 185 * unit, yRadius: 185 * unit).fill()
        white.draw(in: NSRect(x: 0, y: 0, width: size, height: size), from: .zero, operation: .sourceOver, fraction: 1,
                   respectFlipped: false, hints: nil)
    }
}

if arguments.count > 4 { // 見本。明るい背景と暗い背景に並べる
    let colors = Array(arguments[4...])
    save(canvas(240 * colors.count, 560) {
        for (row, white) in [CGFloat(0.16), 0.94].enumerated() {
            NSColor(white: white, alpha: 1).set()
            NSRect(x: 0, y: 280 * row, width: 240 * colors.count, height: 280).fill()
            for (column, hex) in colors.enumerated() {
                let x = 240 * column
                for (pixels, box) in [(400, NSRect(x: x + 20, y: 280 * row + 70, width: 200, height: 200)),
                                      (64, NSRect(x: x + 40, y: 280 * row + 20, width: 32, height: 32))] {
                    appIcon(pixels, hex).draw(in: box, from: .zero, operation: .sourceOver, fraction: 1,
                                              respectFlipped: false, hints: nil)
                }
                ("\(column + 1)  #\(hex)" as NSString).draw(at: NSPoint(x: x + 88, y: 280 * row + 26), withAttributes: [
                    .font: NSFont.systemFont(ofSize: 18), .foregroundColor: row == 0 ? NSColor.white : .black])
            }
        }
    }, output)
    exit(0)
}

for (name, filled, mark) in [("menu-on", true, false), ("menu-off", false, false), ("menu-attention", true, true)] {
    for (scale, suffix) in [(1, ""), (2, "@2x")] {
        save(menuIcon(18 * scale, filled: filled, mark: mark), "\(output)/\(name)\(suffix).png")
    }
}
let set = NSTemporaryDirectory() + "AppIcon.iconset"
try! FileManager.default.createDirectory(atPath: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    save(appIcon(size, background), "\(set)/icon_\(size)x\(size).png")
    save(appIcon(size * 2, background), "\(set)/icon_\(size)x\(size)@2x.png")
}
let iconutil = try! Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set, "-o", output + "/AppIcon.icns"])
iconutil.waitUntilExit()
exit(iconutil.terminationStatus)
