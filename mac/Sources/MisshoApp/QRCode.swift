import AppKit
import CoreImage.CIFilterBuiltins

/// 登録用の QR コード。中央に巻物の絵を置く。
/// 誤り訂正は M、まわりの余白は4マス、絵は幅の28%。試して、いちばん読みやすかった組み合わせ
enum QRCode {
    static func image(_ link: String, size: CGFloat) -> NSImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(link.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage,
              let code = CIContext().createCGImage(output, from: output.extent) else { return nil }
        let whole = CGFloat(code.width - 2 + 8) // もとの絵には余白が1マスずつ付いている
        return NSImage(size: NSSize(width: size, height: size), flipped: false) { frame in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            NSColor.white.setFill() // 暗い画面でも白地のまま
            frame.fill()
            let cell = size / whole
            context.interpolationQuality = .none
            context.draw(code, in: frame.insetBy(dx: 3 * cell, dy: 3 * cell))
            context.interpolationQuality = .high
            let picture = (size - 8 * cell) * 0.28
            NSImage(named: "scroll")?.draw(in: NSRect(x: (size - picture) / 2, y: (size - picture) / 2, width: picture, height: picture))
            return true
        }
    }
}
