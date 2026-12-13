#!/bin/sh
# Builds "Claude Switcher.app" and installs it into ~/Applications.
set -e
cd "$(dirname "$0")"
APP="${1:-$HOME/Applications}/Claude Switcher.app"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -module-cache-path "${TMPDIR:-/tmp}/claude-switcher-modules" \
    -o "$APP/Contents/MacOS/ClaudeSwitcher" Sources/Core.swift Sources/main.swift
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>local.claude-switcher</string>
    <key>CFBundleName</key><string>Claude Switcher</string>
    <key>CFBundleExecutable</key><string>ClaudeSwitcher</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>LSMinimumSystemVersion</key><string>13.0</string>
    <key>LSUIElement</key><true/>
</dict>
</plist>
EOF
codesign --force --sign - "$APP"
echo "Installed: $APP"
