#!/bin/bash
set -e

APP_NAME="OnlineCheck"
BUNDLE_DIR="$APP_NAME.app"
CONTENTS_DIR="$BUNDLE_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

# Clean and create bundle structure
rm -rf "$BUNDLE_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

# Build the binary
echo "Building Swift app..."
swiftc -o "$MACOS_DIR/$APP_NAME" OnlineCheck.swift \
    -framework Cocoa \
    -framework Network \
    -target x86_64-apple-macos10.15

# Create Info.plist
cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>OnlineCheck</string>
    <key>CFBundleIdentifier</key>
    <string>com.alisepar.onlinecheck</string>
    <key>CFBundleName</key>
    <string>OnlineCheck</string>
    <key>CFBundleDisplayName</key>
    <string>Online Check</string>
    <key>CFBundleVersion</key>
    <string>1.0</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>10.15</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
</dict>
</plist>
EOF

# Create app icon (modern network/antenna design)
cat > generate_icon.swift << 'EOF'
import Cocoa

let size = NSSize(width: 512, height: 512)
let image = NSImage(size: size)

image.lockFocus()

// Gradient background (dark blue to lighter blue)
let gradient = NSGradient(starting: NSColor(red: 0.1, green: 0.3, blue: 0.8, alpha: 1.0), 
                         ending: NSColor(red: 0.3, green: 0.5, blue: 1.0, alpha: 1.0))
let backgroundRect = NSRect(origin: .zero, size: size)
gradient?.draw(in: backgroundRect, angle: 45)

// Modern antenna/tower design
NSColor.white.setFill()
NSColor.white.setStroke()

let center = NSPoint(x: size.width/2, y: size.height/2)

// Main tower/antenna body
let towerRect = NSRect(x: center.x - 8, y: center.y - 120, width: 16, height: 180)
NSBezierPath(rect: towerRect).fill()

// Antenna top
let antennaPath = NSBezierPath()
antennaPath.move(to: NSPoint(x: center.x, y: center.y + 60))
antennaPath.line(to: NSPoint(x: center.x - 4, y: center.y + 90))
antennaPath.line(to: NSPoint(x: center.x + 4, y: center.y + 90))
antennaPath.close()
antennaPath.fill()

// Signal waves (3 concentric arcs)
let waveColors = [
    NSColor(white: 1.0, alpha: 0.9),
    NSColor(white: 1.0, alpha: 0.7),
    NSColor(white: 1.0, alpha: 0.5)
]

for (index, color) in waveColors.enumerated() {
    color.setStroke()
    let radius = CGFloat(60 + index * 40)
    let wavePath = NSBezierPath()
    wavePath.lineWidth = 6
    wavePath.lineCapStyle = .round
    
    // Right side waves
    wavePath.appendArc(withCenter: center, radius: radius, startAngle: -45, endAngle: 45)
    wavePath.stroke()
    
    // Left side waves
    let leftWavePath = NSBezierPath()
    leftWavePath.lineWidth = 6
    leftWavePath.lineCapStyle = .round
    leftWavePath.appendArc(withCenter: center, radius: radius, startAngle: 135, endAngle: 225)
    leftWavePath.stroke()
}

// Base/ground
let baseRect = NSRect(x: center.x - 40, y: center.y - 140, width: 80, height: 20)
NSBezierPath(rect: baseRect).fill()

image.unlockFocus()

// Save as PNG
if let tiffData = image.tiffRepresentation,
   let bitmapRep = NSBitmapImageRep(data: tiffData) {
    let pngData = bitmapRep.representation(using: .png, properties: [:])
    try? pngData?.write(to: URL(fileURLWithPath: "icon.png"))
}
EOF

# Generate icon
swiftc -o generate_icon generate_icon.swift -framework Cocoa
./generate_icon

# Convert PNG to ICNS (if sips is available)
if command -v sips >/dev/null 2>&1; then
    mkdir -p icon.iconset
    sips -z 16 16 icon.png --out icon.iconset/icon_16x16.png
    sips -z 32 32 icon.png --out icon.iconset/icon_16x16@2x.png
    sips -z 32 32 icon.png --out icon.iconset/icon_32x32.png
    sips -z 64 64 icon.png --out icon.iconset/icon_32x32@2x.png
    sips -z 128 128 icon.png --out icon.iconset/icon_128x128.png
    sips -z 256 256 icon.png --out icon.iconset/icon_128x128@2x.png
    sips -z 256 256 icon.png --out icon.iconset/icon_256x256.png
    sips -z 512 512 icon.png --out icon.iconset/icon_256x256@2x.png
    sips -z 512 512 icon.png --out icon.iconset/icon_512x512.png
    sips -z 1024 1024 icon.png --out icon.iconset/icon_512x512@2x.png
    
    iconutil -c icns icon.iconset
    cp icon.icns "$RESOURCES_DIR/"
    
    # Update Info.plist to include icon
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string icon" "$CONTENTS_DIR/Info.plist" 2>/dev/null || true
fi

# Cleanup
rm -f generate_icon generate_icon.swift icon.png
rm -rf icon.iconset

echo "Created: $BUNDLE_DIR"
echo "Double-click to run, or drag to Applications folder"
