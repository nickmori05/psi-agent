#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PACKAGE_DIR="$(cd "${SCRIPT_DIR}/.." && pwd)"
APP_BUNDLE="${PACKAGE_DIR}/.build/Psi.app"
CONTENTS_DIR="${APP_BUNDLE}/Contents"
MACOS_DIR="${CONTENTS_DIR}/MacOS"

OPEN_APP=false
for arg in "$@"; do
  case "$arg" in
    --open)
      OPEN_APP=true
      ;;
    *)
      echo "Unknown argument: $arg" >&2
      echo "Usage: $0 [--open]" >&2
      exit 1
      ;;
  esac
done

cd "$PACKAGE_DIR"

# If building with CommandLineTools where MacOSX27.sdk lacks SwiftUIMacros,
# automatically select MacOSX26.sdk when present.
if [[ -z "${SDKROOT:-}" ]] \
   && [[ ! -d "/Applications/Xcode.app" ]] \
   && [[ -d "/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk" ]]; then
  export SDKROOT="/Library/Developer/CommandLineTools/SDKs/MacOSX26.sdk"
fi

swift build
BIN_DIR="$(swift build --show-bin-path)"
BINARY="${BIN_DIR}/PsiApp"

if [[ ! -f "$BINARY" ]]; then
  echo "Expected binary not found at: $BINARY" >&2
  exit 1
fi

rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "${CONTENTS_DIR}/Resources"
cp "$BINARY" "${MACOS_DIR}/PsiApp"
chmod +x "${MACOS_DIR}/PsiApp"
if [[ -f "${PACKAGE_DIR}/Resources/AppIcon.icns" ]]; then
  cp "${PACKAGE_DIR}/Resources/AppIcon.icns" "${CONTENTS_DIR}/Resources/AppIcon.icns"
fi

cat > "${CONTENTS_DIR}/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>en</string>
  <key>CFBundleDisplayName</key>
  <string>Psi Bot</string>
  <key>CFBundleExecutable</key>
  <string>PsiApp</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.psi.macos</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>Psi Bot</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>0.1.0</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSRequiresAquaSystemAppearance</key>
  <false/>
</dict>
</plist>
EOF

echo "Built app bundle at: ${APP_BUNDLE}"

if [[ "$OPEN_APP" == "true" ]]; then
  open "$APP_BUNDLE"
else
  echo "Launch with: ./scripts/run-app.sh --open"
fi
