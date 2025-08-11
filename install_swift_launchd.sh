#!/bin/zsh

set -euo pipefail

# Determine paths
REPO_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_BUNDLE="$REPO_DIR/OnlineCheck.app"
BINARY_PATH="$APP_BUNDLE/Contents/MacOS/OnlineCheck"
LABEL="com.alisepar.onlinecheck.swift"
PLIST_PATH="$HOME/Library/LaunchAgents/$LABEL.plist"
LOG_DIR="$HOME/Library/Logs"
LOG_FILE="$LOG_DIR/online_check_swift.log"

# Build app bundle if needed
if [[ ! -d "$APP_BUNDLE" ]] || [[ "$REPO_DIR/OnlineCheck.swift" -nt "$BINARY_PATH" ]]; then
    echo "Building Swift app bundle..."
    cd "$REPO_DIR"
    ./create_app_bundle.sh
fi

# Ensure app bundle and binary exist
if [[ ! -f "$BINARY_PATH" ]]; then
    echo "Error: OnlineCheck.app not found. Run ./create_app_bundle.sh first."
    exit 1
fi

chmod +x "$BINARY_PATH"
mkdir -p "$HOME/Library/LaunchAgents" "$LOG_DIR"

# Remove old Python version if exists
OLD_LABEL="com.alisepar.onlinecheck"
OLD_PLIST="$HOME/Library/LaunchAgents/$OLD_LABEL.plist"
if [[ -f "$OLD_PLIST" ]]; then
    echo "Removing old Python version..."
    launchctl unload "$OLD_PLIST" 2>/dev/null || true
    rm "$OLD_PLIST"
fi

# Create plist for Swift version
cat >"$PLIST_PATH" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$LABEL</string>
  <key>ProgramArguments</key>
  <array>
    <string>$BINARY_PATH</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <true/>
  <key>StandardOutPath</key>
  <string>$LOG_FILE</string>
  <key>StandardErrorPath</key>
  <string>$LOG_FILE</string>
  <key>ProcessType</key>
  <string>Interactive</string>
</dict>
</plist>
PLIST

# Reload service (safe if not loaded)
if launchctl list | grep -q "$LABEL"; then
  launchctl unload "$PLIST_PATH" || true
fi
launchctl load "$PLIST_PATH"

echo "Installed Swift version: $PLIST_PATH"
echo "Logs: $LOG_FILE"
echo "Status: launchctl list | grep $LABEL"
