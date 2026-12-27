#!/bin/bash
# Missho:M を組み立てる。install を付けたときだけ、普段使いのものと入れ替える
#   ./build.sh         完成版  → .build/MisshoM.app
#   ./build.sh trial   試し用  → .build/trial/MisshoM.app（標準入力の指示で動かせる。中身は Sources/MisshoApp/Trial.swift）
#   ./build.sh universal 配る用 → .build/universal/MisshoM.app（Apple シリコンと Intel の両方で動く1つのアプリ。Xcode は要らない）
#   ./build.sh dmg     配る用のアプリを組み立て、dmg にまとめる → .build/dmg/MisshoM.dmg
#   ./build.sh install 完成版を組み立て、動いているものを終了して ~/Applications/ のものと入れ替え、開く
#                      （前の版は .build/previous/ に1つだけ残す）
set -euo pipefail
cd "$(dirname "$0")"

VERSION="0.9.1"
KIND=release; APP=.build/MisshoM.app; ID=io.github.none-nine.missho # 公開したら変えない
if [ "${1:-}" = "trial" ]; then KIND=debug; APP=.build/trial/MisshoM.app; ID=local.missho.trial; fi
UNIVERSAL=; case "${1:-}" in universal|dmg) UNIVERSAL=1; APP=.build/universal/MisshoM.app ;; esac

swift build -c "$KIND" --product MisshoM
BUNDLE="$APP/Contents"
mkdir -p "$BUNDLE/MacOS" "$BUNDLE/Resources"
rm -f "$BUNDLE/MacOS/"* "$BUNDLE/Resources/"*.* 2>/dev/null || true
BUILT="$(swift build -c "$KIND" --show-bin-path)/MisshoM"
if [ -n "$UNIVERSAL" ]; then
  INTEL=(-c "$KIND" --product MisshoM --triple x86_64-apple-macosx13.0 --scratch-path .build/intel)
  swift build "${INTEL[@]}"
  lipo -create "$BUILT" "$(swift build "${INTEL[@]}" --show-bin-path)/MisshoM" -output "$BUNDLE/MacOS/MisshoM"
  strip -S "$BUNDLE/MacOS/MisshoM" # 組み立てた Mac のフォルダの場所が入った、開発用の情報を外す
else
  cp "$BUILT" "$BUNDLE/MacOS/MisshoM"
fi
cp -R Resources/ "$BUNDLE/Resources/"

cat > "$BUNDLE/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleName</key><string>Missho:M</string>
  <key>CFBundleDisplayName</key><string>Missho:M</string>
  <key>CFBundleExecutable</key><string>MisshoM</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>CFBundleDevelopmentRegion</key><string>en</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>LSMultipleInstancesProhibited</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>This lets phones on the same network find this Mac.</string>
  <key>NSBonjourServices</key><array><string>_missho._tcp</string></array>
</dict>
</plist>
EOF
plutil -lint "$BUNDLE/Info.plist" "$BUNDLE/Resources/"*.lproj/*.strings >/dev/null
codesign --force --sign - "$APP" 2>/dev/null  # 自分の Mac 用の署名（アドホック署名）
echo "組み立てました: mac/$APP"

if [ "${1:-}" = "dmg" ]; then
  # 開いた窓で、アプリを隣の「アプリケーション」へドラッグして入れてもらう
  WORK="$(mktemp -d)"
  trap 'rm -r "$WORK"' EXIT
  chmod 755 "$WORK" # ほかの利用者の Mac でも中が見えるように
  ditto "$APP" "$WORK/MisshoM.app"
  ln -s /Applications "$WORK/Applications"
  # 窓の背景と、アイコンの位置。Tools/dmg/make.sh で作ったもの
  mkdir "$WORK/.background"
  cp Tools/dmg/background.tiff "$WORK/.background/"
  cp Tools/dmg/DS_Store "$WORK/.DS_Store"
  mkdir -p .build/dmg
  hdiutil create -quiet -ov -volname Missho -srcfolder "$WORK" -fs HFS+ -format UDZO .build/dmg/MisshoM.dmg
  echo "まとめました: mac/.build/dmg/MisshoM.dmg"
  shasum -a 256 .build/dmg/MisshoM.dmg | cut -d' ' -f1 | sed 's/^/SHA-256: /'
fi

if [ "${1:-}" = "install" ]; then
  PLACE="$HOME/Applications/MisshoM.app"
  RUNNING="$PLACE/Contents/MacOS/MisshoM"
  if pgrep -f "$RUNNING" >/dev/null; then
    osascript -e "tell application id \"$ID\" to quit" >/dev/null
    for _ in $(seq 20); do pgrep -f "$RUNNING" >/dev/null || break; sleep 0.5; done
    if pgrep -f "$RUNNING" >/dev/null; then echo "Missho:M が終了しないので、入れ替えをやめました" >&2; exit 1; fi
  fi
  mkdir -p "$HOME/Applications" .build/previous
  if [ -d "$PLACE" ]; then
    rm -r .build/previous
    mkdir .build/previous
    mv "$PLACE" .build/previous/
  fi
  cp -R "$APP" "$PLACE"
  open "$PLACE"
  echo "入れ替えて開きました: $PLACE"
fi
