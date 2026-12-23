#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "$0")" && pwd)"
SRC_DIR="$DIR/src/macos"
APP_NAME="PortForwardManager"
APP_BUNDLE="$DIR/${APP_NAME}.app"
CONTENTS_DIR="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RES_DIR="$CONTENTS_DIR/Resources"
BIN_PATH="$MACOS_DIR/$APP_NAME"

if ! command -v swiftc >/dev/null 2>&1; then
    echo "[ERROR] 未找到 Swift 编译器 (swiftc)。请先运行: xcode-select --install"
    exit 1
fi

ARCH="$(uname -m)"
if [ "$ARCH" = "arm64" ]; then
    TARGET="arm64-apple-macosx12.0"
else
    TARGET="x86_64-apple-macosx12.0"
fi

echo "[INFO] 正在编译 ${APP_NAME} (目标架构: ${TARGET})..."

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RES_DIR"

CACHE_DIR="/tmp/pfm-swift-module-cache"
mkdir -p "$CACHE_DIR"

swiftc \
    -O \
    -target "$TARGET" \
    -module-cache-path "$CACHE_DIR" \
    -framework Cocoa \
    -framework Security \
    -o "$BIN_PATH" \
    "$SRC_DIR/Models.swift" \
    "$SRC_DIR/CryptoAndWebDav.swift" \
    "$SRC_DIR/SystemUtils.swift" \
    "$SRC_DIR/Forwarder.swift" \
    "$SRC_DIR/Dialogs.swift" \
    "$SRC_DIR/MainWindow.swift" \
    "$SRC_DIR/main.swift"

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>PortForwardManager</string>
    <key>CFBundleDisplayName</key>
    <string>端口转发管理器</string>
    <key>CFBundleIdentifier</key>
    <string>com.portforwardmanager.app</string>
    <key>CFBundleVersion</key>
    <string>1.0.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleExecutable</key>
    <string>PortForwardManager</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>12.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

# Generate AppIcon.icns programmatically (zero external image assets required)
swift -module-cache-path "$CACHE_DIR" - "$RES_DIR/AppIcon.icns" << 'SWIFT_EOF'
import Cocoa

let outPath = CommandLine.arguments[1]

func renderIcon(px: Int) -> Data {
    let size = CGFloat(px)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: px,
        pixelsHigh: px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .calibratedRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = ctx
    ctx.shouldAntialias = true

    let scale = size / 32.0
    let bgRect = NSRect(x: 1 * scale, y: 1 * scale, width: 30 * scale, height: 30 * scale)
    let bgPath = NSBezierPath(roundedRect: bgRect, xRadius: 7 * scale, yRadius: 7 * scale)
    NSColor(calibratedRed: 37/255.0, green: 99/255.0, blue: 235/255.0, alpha: 1.0).setFill()
    bgPath.fill()

    NSColor.white.setStroke()
    let lw = 2.4 * scale

    let topArrow = NSBezierPath()
    topArrow.lineWidth = lw
    topArrow.lineCapStyle = .round
    topArrow.lineJoinStyle = .round
    topArrow.move(to: NSPoint(x: 7 * scale, y: 21 * scale))
    topArrow.line(to: NSPoint(x: 24 * scale, y: 21 * scale))
    topArrow.move(to: NSPoint(x: 19 * scale, y: 25 * scale))
    topArrow.line(to: NSPoint(x: 24 * scale, y: 21 * scale))
    topArrow.line(to: NSPoint(x: 19 * scale, y: 17 * scale))
    topArrow.stroke()

    let bottomArrow = NSBezierPath()
    bottomArrow.lineWidth = lw
    bottomArrow.lineCapStyle = .round
    bottomArrow.lineJoinStyle = .round
    bottomArrow.move(to: NSPoint(x: 25 * scale, y: 11 * scale))
    bottomArrow.line(to: NSPoint(x: 8 * scale, y: 11 * scale))
    bottomArrow.move(to: NSPoint(x: 13 * scale, y: 15 * scale))
    bottomArrow.line(to: NSPoint(x: 8 * scale, y: 11 * scale))
    bottomArrow.line(to: NSPoint(x: 13 * scale, y: 7 * scale))
    bottomArrow.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func appendUInt32BE(_ data: inout Data, _ val: UInt32) {
    var be = val.bigEndian
    withUnsafeBytes(of: &be) { data.append(contentsOf: $0) }
}

let chunksSpec: [(String, Int)] = [
    ("icp4", 16),
    ("icp5", 32),
    ("icp6", 64),
    ("ic07", 128),
    ("ic08", 256),
    ("ic09", 512),
    ("ic10", 1024),
    ("ic11", 32),
    ("ic12", 64),
    ("ic13", 256),
    ("ic14", 512)
]

var pngCache: [Int: Data] = [:]
var body = Data()
for (ostype, px) in chunksSpec {
    let png = pngCache[px] ?? {
        let d = renderIcon(px: px)
        pngCache[px] = d
        return d
    }()
    body.append(contentsOf: ostype.utf8)
    appendUInt32BE(&body, UInt32(8 + png.count))
    body.append(png)
}

var icns = Data()
icns.append(contentsOf: "icns".utf8)
appendUInt32BE(&icns, UInt32(8 + body.count))
icns.append(body)
try! icns.write(to: URL(fileURLWithPath: outPath))
SWIFT_EOF

if command -v codesign >/dev/null 2>&1; then
    codesign --force --deep --sign - "$APP_BUNDLE" >/dev/null 2>&1 || true
fi

echo "[OK] 编译成功: $APP_BUNDLE"
file "$BIN_PATH"
du -sh "$APP_BUNDLE"
