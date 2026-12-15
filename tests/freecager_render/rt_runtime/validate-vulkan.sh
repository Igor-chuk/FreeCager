#!/usr/bin/env bash
# Linux, native Vulkan pipeline on hardware or lavapipe. Keep the fixture's image
# assertions AND fail when software renders a plausible image after invalid API use.
set -euo pipefail
engine="$(realpath "${1:?pass an editor binary}")"
expected="${2:?use vulkan on hardware or software-vulkan on lavapipe}"
case "$expected" in vulkan) args=();; software-vulkan) args=(--allow-software-lab);; *) exit 2;; esac
out="${CAGE_PROOF:-$(mktemp -d)}"
mkdir -p "$out"; out="$(realpath "$out")"; root="$(cd "$(dirname "$0")" && pwd)"
export CAGE_PROOF="$out" CAGE_EXPECT_BACKEND="$expected" CAGE_EXPECT_DRIVER=vulkan
export VK_INSTANCE_LAYERS=VK_LAYER_KHRONOS_validation VK_LOADER_DEBUG=layer
export VK_LAYER_ENABLES=VK_VALIDATION_FEATURE_ENABLE_SYNCHRONIZATION_VALIDATION_EXT
timeout 240 "$engine" --path "$root" --rendering-method forward_plus --rendering-driver vulkan --audio-driver Dummy --gpu-validation -- "${args[@]}" >"$out/validation.log" 2>&1
if ! grep -Eq 'Insert instance layer.*VK_LAYER_KHRONOS_validation' "$out/validation.log"; then
	echo "Khronos validation layer not verified; see $out/validation.log" >&2; exit 1
fi
if grep -Eq 'ERROR: VALIDATION|Validation Error:|VUID-|SYNC-HAZARD-' "$out/validation.log"; then
	grep -m 5 -En 'ERROR: VALIDATION|Validation Error:|VUID-|SYNC-HAZARD-' "$out/validation.log" >&2
	exit 1
fi
python3 - "$out/result.json" <<'PY'
import json,sys
report=json.load(open(sys.argv[1])); assert report["passed"] and not report["failures"], report
print("PASS: native RT images and Vulkan core/synchronization validation")
PY
