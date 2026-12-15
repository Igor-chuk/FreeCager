#!/usr/bin/env bash
# Build an independent Linux acceptance executable from a matching release template.
set -euo pipefail

if [[ $# != 3 ]]; then
  printf 'Usage: %s EDITOR LINUX_RELEASE_TEMPLATE OUTPUT_EXECUTABLE\n' "$0" >&2
  exit 2
fi
editor=$(realpath -- "$1")
template=$(realpath -- "$2")
output=$(realpath -m -- "$3")
case "$template" in *\"*|*$'\n'*) printf 'Unsafe template path\n' >&2; exit 2;; esac
test -x "$editor"
test -f "$template"
test ! -e "$output"
test ! -e "$output.pck"
mkdir -p "$(dirname "$output")"
fixture=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
mkdir "$tmp/fixture"
export XDG_DATA_HOME="$tmp/data" XDG_CACHE_HOME="$tmp/cache" XDG_CONFIG_HOME="$tmp/config"
cp "$fixture/"{project.godot,main.tscn,crate.tscn,probe.gd} "$tmp/fixture/"
cat > "$tmp/fixture/export_presets.cfg" <<PRESET
[preset.0]
name="RT acceptance Linux"
platform="Linux"
runnable=true
dedicated_server=false
custom_features=""
export_filter="all_resources"
include_filter=""
exclude_filter=""
export_path=""

[preset.0.options]
custom_template/release="$template"
binary_format/architecture="x86_64"
binary_format/embed_pck=true
PRESET
"$editor" --headless --editor --path "$tmp/fixture" --import
"$editor" --headless --path "$tmp/fixture" --export-release "RT acceptance Linux" "$output"
test -x "$output"
test ! -e "$output.pck"
sha256sum -- "$output"
