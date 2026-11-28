#!/bin/bash
# Build locally named Release products against the same pinned dependencies.
set -euo pipefail
cd "$(dirname "$0")/../.."
root=$PWD
case "${1:-}" in
    baseline) label=Baseline; bundle_id=local.flowvision.deletebaseline ;;
    test) label=Test; bundle_id=local.flowvision.deletetest ;;
    *) echo "Usage: $0 baseline|test" >&2; exit 2 ;;
esac
build_dir="${FV_BENCH_DIR:-$root/tools/delete-benchmark/.build}"
mkdir -p "$build_dir"
build_dir=$(cd "$build_dir" && pwd)
mkdir -p "$build_dir/deps" "$build_dir/logs"

download() {
    local url=$1 file="$build_dir/deps/$2" checksum=$3
    if [[ ! -f "$file" ]]; then
        curl --fail --location --retry 2 "$url" --output "$file.part"
        mv "$file.part" "$file"
    fi
    echo "$checksum  $file" | shasum -a 256 --check --status
}

swift_package() {
    local name=$1 repository=$2 revision=$3 checksum=$4
    download "https://codeload.github.com/$repository/tar.gz/$revision" "$name" "$checksum"
    if [[ ! -f "$build_dir/$name/.flowvision-$revision" ]]; then
        mkdir -p "$build_dir/$name"
        tar -xzf "$build_dir/deps/$name" -C "$build_dir/$name" --strip-components 1
        touch "$build_dir/$name/.flowvision-$revision"
    fi
}

swift_package BTree attaswift/BTree 407fda73e18cc9df9130453ee36f73408c22408f 511074baf5824e2d9f15c1b9dff3ce15eeff76a81394391e3335d6272f8abd9d
swift_package Settings sindresorhus/Settings f41475771f65379ca10852c95119a7f53f0de5a5 a6726ceb42de67d4bd86ce3566cc29c4ea9680dfff6ac8a95fc60308fa1fc9ad
frameworks="$build_dir/ffmpeg-kit-build/bundle-apple-xcframework-macos"
download "https://github.com/netdcy/ffmpeg-kit/releases/download/v6.0/ffmpeg-kit-full-gpl-6.0-macos-xcframework.zip" ffmpeg.zip 412b1b57c91435b69d7a728162611bbabdb384020aee5b558ceedf3944d94d0d
if [[ ! -f "$frameworks/.flowvision-6.0" ]]; then
    mkdir -p "$frameworks"
    unzip -oq "$build_dir/deps/ffmpeg.zip" -d "$frameworks"
    touch "$frameworks/.flowvision-6.0"
fi

variant=pr-probe-$1
source_dir="$build_dir/$variant-source"
derived="$build_dir/$variant-derived"
output="$build_dir/delete-probes"
mkdir -p "$source_dir" "$output"
if [[ "$1" == baseline ]]; then
    git archive d16f20ee7454348840bb40c9d67313c06839c9b4 FlowVision FlowVision.xcodeproj Base.xcconfig | tar -x -C "$source_dir"
else
    rsync -a --delete FlowVision/ "$source_dir/FlowVision/"
    rsync -a --delete --exclude xcuserdata FlowVision.xcodeproj/ "$source_dir/FlowVision.xcodeproj/"
    cp Base.xcconfig "$source_dir/"
fi
bundle_id="$bundle_id.probe"
python3 tools/delete-benchmark/instrument.py "$source_dir" "$label"

# Target-specific identity overrides keep SwiftPM product names intact.
# Keep the module name used by the original AppKit storyboard.
python3 - "$source_dir" "$label" "$bundle_id" <<'PY'
from pathlib import Path
import sys
root, label, bundle_id = sys.argv[1:]
display_name = f"FlowVision {label} Probe"
project = Path(root) / "FlowVision.xcodeproj/project.pbxproj"
settings = project.read_text()
for old, new in [
    ("PRODUCT_BUNDLE_IDENTIFIER = netdcy.FlowVision;", f"PRODUCT_BUNDLE_IDENTIFIER = {bundle_id};"),
    ('PRODUCT_NAME = "$(TARGET_NAME)";', f'PRODUCT_NAME = "FlowVision {label}";\n\t\t\t\tPRODUCT_MODULE_NAME = FlowVision;'),
    ("INFOPLIST_KEY_CFBundleDisplayName = FlowVision;", f'INFOPLIST_KEY_CFBundleDisplayName = "{display_name}";'),
]:
    if old not in settings:
        sys.exit(f"Missing expected Xcode setting: {old}")
    settings = settings.replace(old, new)
project.write_text(settings)
plist = Path(root) / "FlowVision/Info.plist"
plist.write_text(plist.read_text().replace("<string>Default</string>", "<string>Alternate</string>"))
PY

log="$build_dir/logs/$variant.log"
if ! xcodebuild -project "$source_dir/FlowVision.xcodeproj" -scheme FlowVision \
    -configuration Release -destination "platform=macOS,arch=$(uname -m)" \
    -derivedDataPath "$derived" -clonedSourcePackagesDirPath "$build_dir/packages" \
    -onlyUsePackageVersionsFromResolvedFile CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- \
    DEVELOPMENT_TEAM= ONLY_ACTIVE_ARCH=YES MACOSX_DEPLOYMENT_TARGET=12.0 build > "$log" 2>&1; then
    grep -E 'error:|fatal:|BUILD FAILED' "$log" >&2 || tail -n 25 "$log" >&2
    exit 1
fi
name="FlowVision $label.app"
product="$derived/Build/Products/Release/$name"
[[ "$(plutil -extract CFBundleIdentifier raw "$product/Contents/Info.plist")" == "$bundle_id" ]]
rsync -a --delete "$product/" "$output/$name/"
codesign --verify --deep --strict "$output/$name"
echo "$output/$name"
