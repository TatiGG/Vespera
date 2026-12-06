#!/bin/bash
# Build the existing package and bundle exactly the binary reported by SwiftPM.
set -euo pipefail
script_directory="$(cd "$(dirname "$0")" && pwd)"
project_directory="$(cd "$script_directory/.." && pwd)"
configuration="${1:-debug}"
destination="${2:-$project_directory/Build/Vespera.app}"
scratch="${PLATEN_BUILD_SCRATCH:-$project_directory/.build-app}"
if [[ $# -gt 2 || ( "$configuration" != debug && "$configuration" != release ) ]]; then
    printf 'Usage: %s [debug|release] [/absolute/path/Vespera.app]\n' "$0" >&2
    exit 2
fi
if [[ "$destination" != /* || "$destination" != *.app ]]; then
    printf 'Destination must be an absolute .app path.\n' >&2
    exit 2
fi
if [[ -e "$destination" || -L "$destination" ]]; then
    printf 'Destination already exists; choose a new path: %s\n' "$destination" >&2
    exit 2
fi
build_system_args=()
if [[ -n "${PLATEN_BUILD_SYSTEM:-}" ]]; then build_system_args=(--build-system "$PLATEN_BUILD_SYSTEM"); fi
swift build "${build_system_args[@]}" --package-path "$project_directory" --scratch-path "$scratch" --disable-sandbox --configuration "$configuration" --product PlatenMac
binary_directory="$(swift build "${build_system_args[@]}" --package-path "$project_directory" --scratch-path "$scratch" --disable-sandbox --configuration "$configuration" --show-bin-path)"
source_binary="$binary_directory/PlatenMac"
[[ -x "$source_binary" ]] || { printf 'Built executable not found: %s\n' "$source_binary" >&2; exit 1; }
parent="$(dirname "$destination")"
mkdir -p "$parent"
staging="$(mktemp -d "$parent/.platenmac-package.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
# File Provider can attach FinderInfo to a .app folder while codesign is working.
# Build and strictly verify a generic bundle before publishing its .app name.
bundle="$staging/UnsignedBundle"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
/usr/bin/ditto --norsrc --noextattr "$source_binary" "$bundle/Contents/MacOS/PlatenMac"
cmp -s "$source_binary" "$bundle/Contents/MacOS/PlatenMac"
for resources in "$binary_directory/"*.bundle; do
    [[ -d "$resources" ]] || continue
    /usr/bin/ditto --norsrc --noextattr "$resources" "$bundle/Contents/Resources/$(basename "$resources")"
done
cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
<key>CFBundleExecutable</key><string>PlatenMac</string>
<key>CFBundleIdentifier</key><string>local.platenmac.preview</string>
<key>CFBundleName</key><string>Vespera</string>
<key>CFBundleDisplayName</key><string>Vespera</string>
<key>CFBundleDevelopmentRegion</key><string>ru</string>
<key>CFBundleLocalizations</key><array><string>ru</string><string>en</string></array>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>CFBundleVersion</key><string>8</string>
<key>LSMinimumSystemVersion</key><string>13.0</string>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
# Shared app identity and version metadata.
release_info="$project_directory/Sources/PlatenMac/Resources/AppInfo.plist"
for key in CFBundleIdentifier CFBundleName CFBundleDisplayName CFBundleShortVersionString CFBundleVersion; do
    value=$(/usr/libexec/PlistBuddy -c "Print :$key" "$release_info")
    /usr/libexec/PlistBuddy -c "Set :$key $value" "$bundle/Contents/Info.plist"
done
/usr/bin/plutil -lint "$bundle/Contents/Info.plist"
if [[ -f "$project_directory/Sources/PlatenMac/Resources/Vespera.icns" ]]; then
    /usr/bin/ditto --norsrc --noextattr "$project_directory/Sources/PlatenMac/Resources/Vespera.icns" "$bundle/Contents/Resources/Vespera.icns"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string Vespera.icns" "$bundle/Contents/Info.plist"
fi
# Record provenance before signing (signing changes the executable's hash).
{
    printf 'Configuration: %s\n' "$configuration"
    printf 'Source SHA-256: '
    /usr/bin/shasum -a 256 "$source_binary" | /usr/bin/awk '{print $1}'
    /usr/bin/swift --version
} > "$bundle/Contents/Resources/BuildInfo.txt"
# Finder metadata can be attached automatically in shared folders. Clear it only
# from this newly created staging bundle; never modify the source executable.
/usr/bin/xattr -cr "$bundle"
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$bundle"
[[ ! -e "$destination" && ! -L "$destination" ]] || { printf 'Destination appeared while building; aborted.\n' >&2; exit 1; }
mv "$bundle" "$destination"
# A cloud-backed destination may add FinderInfo to its root; verify the signed
# executable and resources again after publishing without strict metadata rules.
/usr/bin/codesign --verify --deep --verbose=2 "$destination"
printf 'Built: %s\n' "$destination"
