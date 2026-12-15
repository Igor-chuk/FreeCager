#!/usr/bin/env bash
# Usage: bash review/verify-abi.sh /absolute/path/to/dir/containing/libfcrt.so
set -euo pipefail
lib=$(cd "${1:?pass the library directory}" && pwd)
here=$(cd "$(dirname "$0")" && pwd)
if [[ -f "$here/../include/fcrt.h" ]]; then
  hdr="$here/../include"
else
  hdr="$here/../freecager-standalone-rt/include"
fi
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT
"${CC:-cc}" -std=c11 -O2 -Wall -Wextra -Wpedantic -Werror -I "$hdr" \
  "$here/abi_consumer.c" -L "$lib" -Wl,-rpath,"$lib" -lfcrt -lm -o "$scratch/abi_consumer"
printf '%s\n' 'ELF dynamic dependencies:'
readelf -d "$lib/libfcrt.so" | grep 'NEEDED'
if readelf -d "$lib/libfcrt.so" | grep 'NEEDED' | grep -Eiq 'vulkan|libEGL|libGL|OpenCL|cuda|optix'; then
  echo 'Unexpected hard GPU dependency' >&2
  exit 1
fi
printf '%s\n' 'Strictly CPU/Auto:'
VK_DRIVER_FILES=/nonexistent/freecager-invalid-icd.json EGL_PLATFORM=surfaceless \
  "$scratch/abi_consumer"
LD_DEBUG=libs "$scratch/abi_consumer" > "$scratch/loader.log" 2>&1
if grep -Eiq 'find library=.*(vulkan|libegl|libgles|libglx|opencl|cuda|optix)' "$scratch/loader.log"; then
  echo 'Unexpected GPU loader on the CPU/Auto path' >&2
  exit 1
fi
if [[ "${FCRT_CHECK_SOFTWARE_GL:-0}" == 1 ]]; then
  printf '%s\n' 'Optional OpenGL ES compute, force Mesa software:'
  LIBGL_ALWAYS_SOFTWARE=1 VK_DRIVER_FILES=/nonexistent/freecager-invalid-icd.json \
    "$scratch/abi_consumer" gl
fi
