#!/bin/sh
set -eu
cd "$(dirname "$0")/.."

build="$PWD/build/macos"
mkdir -p "$build"
cargo build --locked --release --message-format=json-render-diagnostics > "$build/cargo.jsonl"
# Use Cargo's selected output, even if other versions or profiles are cached.
ghostty=$(python3 - "$build/cargo.jsonl" <<'PY'
import json, sys
from pathlib import Path

for item in map(json.loads, open(sys.argv[1])):
    if item["reason"] == "build-script-executed" and "ghostty-vt-sys" in item["package_id"]:
        root = Path(item["out_dir"]) / "prebuilt/ghostty-vt.xcframework/macos-arm64_x86_64"
        if (root / "Headers/ghostty/vt.h").exists():
            print(root)
            break
else:
    sys.exit("Expected the macOS libghostty-vt XCFramework. Unset GHOSTTY_VT_LIB_DIR and GHOSTTY_VT_FROM_SOURCE.")
PY
)
prefix=${CMAKE_PREFIX_PATH:-"$(brew --prefix)"}
cmake -S . -B "$build" -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_PREFIX_PATH="$prefix" -DQT_ADDITIONAL_PACKAGES_PREFIX_PATH="$prefix" \
    -DGHOSTTY_MACOS="$ghostty"
cmake --build "$build" --parallel
app="$build/Manyworlds.app"
icons="$build/Manyworlds.iconset"
mkdir -p "$icons" "$app/Contents/Resources"
for size in 16 32 128 256 512; do
    file="$icons/icon_${size}x${size}"
    sips -s format png -Z "$size" gui/Manyworlds.svg --out "$file.png" >/dev/null
    sips -s format png -Z "$((size * 2))" gui/Manyworlds.svg --out "$file@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Contents/Resources/Manyworlds.icns"
install -m 755 "${CARGO_TARGET_DIR:-target}/release/mw" "$app/Contents/MacOS/mw"
codesign --force --sign - "$app/Contents/MacOS/mw"
codesign --force --sign - "$app"
echo "Run: open \"$app\""
