#!/bin/bash
# dmg を開いた窓の見た目（背景の絵と、アイコンの位置）を作る。変えたときだけ動かし、できた background.tiff と DS_Store をコミットする。
# 位置は Finder に覚えさせるので、窓が一瞬開き、Finder を操作する許可を聞かれることがある。先に ./build.sh dmg を実行しておく
set -euo pipefail
cd "$(dirname "$0")"
WORK="$(mktemp -d /tmp/missho.XXXXXX)" # ここの場所が DS_Store に残るので、この Mac に固有でない所で作る
trap 'hdiutil detach -quiet /Volumes/Missho 2>/dev/null || true; rm -r "$WORK"' EXIT
if [ -e /Volumes/Missho ]; then echo "「Missho」の dmg を取り出してから、やり直してください" >&2; trap - EXIT; exit 1; fi

cat > "$WORK/draw.swift" <<'SWIFT'
import AppKit
// 600×400。左右のアイコンの間に矢印を1本
for scale in [1, 2] {
    let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 600 * scale, pixelsHigh: 400 * scale, bitsPerSample: 8, samplesPerPixel: 4,
                                 hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    image.size = NSSize(width: 600, height: 400)
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: image)
    NSColor(red: 0.961, green: 0.945, blue: 0.902, alpha: 1).setFill() // 巻物の紙の色
    NSRect(x: 0, y: 0, width: 600, height: 400).fill()
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: 276, y: 210)); arrow.line(to: NSPoint(x: 324, y: 210))
    arrow.move(to: NSPoint(x: 304, y: 230)); arrow.line(to: NSPoint(x: 324, y: 210)); arrow.line(to: NSPoint(x: 304, y: 190))
    (arrow.lineWidth, arrow.lineCapStyle, arrow.lineJoinStyle) = (6, .round, .round)
    NSColor(red: 0.122, green: 0.176, blue: 0.302, alpha: 1).setStroke() // アイコンと同じ紺
    arrow.stroke()
    try! image.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: "\(CommandLine.arguments[1])/\(scale).png"))
}
SWIFT
swiftc "$WORK/draw.swift" -o "$WORK/draw"
"$WORK/draw" "$WORK"
tiffutil -cathidpicheck "$WORK/1.png" "$WORK/2.png" -out background.tiff

mkdir -p "$WORK/in/.background"
ditto ../../.build/universal/MisshoM.app "$WORK/in/MisshoM.app"
ln -s /Applications "$WORK/in/Applications"
cp background.tiff "$WORK/in/.background/"
hdiutil create -quiet -volname Missho -srcfolder "$WORK/in" -fs HFS+ -format UDRW "$WORK/rw.dmg"
hdiutil attach -quiet -noautoopen "$WORK/rw.dmg"
osascript <<'APPLE'
set backdropFile to POSIX file "/Volumes/Missho/.background/background.tiff" as alias
tell application "Finder"
    tell disk "Missho"
        open
        delay 1
        tell container window
            set current view to icon view
            set toolbar visible to false
            set statusbar visible to false
            set pathbar visible to false
            set bounds to {300, 200, 900, 628}
        end tell
        tell icon view options of container window
            set arrangement to not arranged
            set icon size to 112
            set text size to 13
            set shows item info to false
            set background picture to backdropFile
        end tell
        set position of item "MisshoM.app" to {160, 185}
        set position of item "Applications" to {440, 185}
        update without registering applications
        delay 2
        close
    end tell
end tell
APPLE
for _ in $(seq 20); do [ -s /Volumes/Missho/.DS_Store ] && break; sleep 0.5; done
sync; sleep 1
cp /Volumes/Missho/.DS_Store DS_Store
/usr/bin/python3 hide_tabs.py DS_Store
echo "作りました: mac/Tools/dmg/background.tiff、DS_Store"
