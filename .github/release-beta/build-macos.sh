#!/usr/bin/env bash
# Run from the full engine source checkout on a GitHub-hosted native macOS runner.
set -euo pipefail

readonly version=0.0.1-beta.1
readonly source_sha=02f0a79108bb8e903403e965480852f840cef1e2
readonly arch="${CAGE_MACOS_ARCH:-arm64}"
case "$arch" in
    arm64) min_os=13.0; cpu="Apple Silicon"; metal=yes; desc="Metal / OpenGL Compatibility" ;;
    x86_64) min_os=11.0; cpu="Intel"; metal=no; desc="OpenGL Compatibility only" ;;
    *) echo "Unsupported macOS architecture: $arch" >&2; exit 64 ;;
esac
out="${1:-$PWD/freecager-artifacts}"
[[ $(uname -s) == Darwin && $(uname -m) == "$arch" ]]
[[ $(git rev-parse HEAD) == "$source_sha" ]]
git diff --exit-code HEAD --
test -f SConstruct
xcodebuild -version
xcrun --sdk macosx --show-sdk-path
mkdir -p "$out"
out=$(cd "$out" && pwd -P)
readonly out
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
common=(platform=macos arch="$arch" production=yes dev_build=no optimize=speed debug_symbols=no lto=none accesskit=no angle=no metal="$metal" vulkan=no)
python3 -m SCons "${common[@]}" target=editor -j"${CAGE_MACOS_JOBS:-3}"
editor="bin/godot.macos.editor.$arch"
test -x "$editor"
lipo "$editor" -verify_arch "$arch"
file "$editor"

app="$scratch/release/FreeCager.app"
mkdir -p "$scratch/release"
ditto misc/dist/macos_tools.app "$app"
mkdir -p "$app/Contents/MacOS"
install -m 755 "$editor" "$app/Contents/MacOS/FreeCager"

python3 - "$app/Contents/Info.plist" "$version" "$arch" "$min_os" <<'PY'
import plistlib
import sys
from pathlib import Path
p = Path(sys.argv[1])
with p.open("rb") as f:
    data = plistlib.load(f)
data.update(
    CFBundleExecutable="FreeCager",
    CFBundleName="FreeCager",
    CFBundleDisplayName="FreeCager",
    CFBundleIdentifier="io.github.igor-chuk.freecager",
    CFBundleShortVersionString="0.0.1",
    CFBundleVersion="1",
    FreeCagerReleaseVersion=sys.argv[2],
    LSArchitecturePriority=[sys.argv[3]],
    LSMinimumSystemVersion=sys.argv[4],
    LSMinimumSystemVersionByArchitecture={sys.argv[3]: sys.argv[4]},
)
with p.open("wb") as f:
    plistlib.dump(data, f)
PY
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --deep --strict --verbose=2 "$app"

for f in LICENSE.txt COPYRIGHT.txt AUTHORS.md; do cp "$f" "$scratch/release/"; done
cat > "$scratch/release/README.txt" <<INFO
FreeCager $version | macOS $min_os+ | $cpu ($arch)
Source: https://github.com/Igor-chuk/FreeCager/commit/$source_sha

Open FreeCager.app after extracting this archive.
This beta is ad-hoc signed, not Developer ID signed or notarized.
Gatekeeper may block the first launch of the downloaded app. Verify the SHA-256
against the release before deciding whether to approve an app in System Settings.
The build uses $desc; this beta has no Vulkan RT or external
Vulkan graphics-adapter execution on macOS. Only $arch is supported by this archive.
Compilation on a hosted machine is not a GPU performance qualification.

Распакуй архив и открой FreeCager.app. Архитектура этого архива: $cpu ($arch).
Бета подписана ad-hoc, без Developer ID и нотариализации. Перед разрешением
первого запуска сравни SHA-256 с релизом. Vulkan RT и Vulkan-адаптеры не входят
в этот macOS-бинарник.
INFO
asset="FreeCager-$version-macOS-$arch.zip"
(
  cd "$scratch/release"
  /usr/bin/zip -q -r -y "$out/$asset" FreeCager.app LICENSE.txt COPYRIGHT.txt AUTHORS.md README.txt
)
unzip -qt "$out/$asset"
ditto -x -k "$out/$asset" "$scratch/extracted"
unpacked="$scratch/extracted/FreeCager.app"
exe="$unpacked/Contents/MacOS/FreeCager"
test -x "$exe"
lipo "$exe" -verify_arch "$arch"
codesign --verify --deep --strict --verbose=2 "$unpacked"
mkdir -p "$scratch/smoke" "$scratch/home/Library/Application Support" "$scratch/home/Library/Caches"
export HOME="$scratch/home"
cat > "$scratch/smoke/project.godot" <<'PROJECT'
config_version=5
[application]
config/name="FreeCager macOS release smoke"
PROJECT
cat > "$scratch/smoke/smoke.gd" <<'SCRIPT'
extends SceneTree

func _initialize():
    var ok := Engine.has_singleton("CageGraphicsSettings")
    print("FREECAGER_RUNTIME=", ok)
    quit(0 if ok else 1)
SCRIPT
"$exe" --headless --version | tee "$out/macOS-$arch-test.log"
"$exe" --headless --path "$scratch/smoke" --editor --import --quit 2>&1 | tee -a "$out/macOS-$arch-test.log"
"$exe" --headless --path "$scratch/smoke" --script res://smoke.gd 2>&1 | tee -a "$out/macOS-$arch-test.log"
grep -q 'FREECAGER_RUNTIME=true' "$out/macOS-$arch-test.log"
if grep -E '^SCRIPT ERROR:|^ERROR:' "$out/macOS-$arch-test.log"; then
    echo 'Unexpected error during packaged macOS smoke test' >&2
    exit 1
fi

if [[ ${CAGE_MACOS_TEMPLATES:-0} == 1 ]]; then
    # Godot macOS export presets default to Universal; when using these native-only
    # templates choose Binary Format -> Architecture -> the selected architecture and set custom ZIP.
    python3 -m SCons "${common[@]}" target=template_release -j"${CAGE_MACOS_JOBS:-3}"
    python3 -m SCons "${common[@]}" target=template_debug -j"${CAGE_MACOS_JOBS:-3}"
    ditto misc/dist/macos_template.app "$scratch/macos_template.app"
    mkdir -p "$scratch/macos_template.app/Contents/MacOS"
    for variant in release debug; do
        template="$scratch/macos_template.app/Contents/MacOS/godot_macos_$variant.$arch"
        install -m 755 "bin/godot.macos.template_$variant.$arch" "$template"
        lipo "$template" -verify_arch "$arch"
        "$template" --headless --version
    done
    (
        cd "$scratch"
        /usr/bin/zip -q -r -y "$out/FreeCager-$version-macOS-$arch-templates.zip" macos_template.app
    )
    unzip -qt "$out/FreeCager-$version-macOS-$arch-templates.zip"
fi
(cd "$out" && shasum -a 256 FreeCager-*-macOS-$arch*.zip > SHA256SUMS-macOS-$arch.txt)
