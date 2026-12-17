# OpenEXR Movie Maker fixture

A real FreeCager binary built with `module_tinyexr_enabled=yes`, a windowed renderer and FFmpeg with floating-point EXR decoding are required. The fixture contains moving lit 3D geometry, precise linear color chips and an authored test tone. It uses no external asset.

```sh
ENGINE=/absolute/path/to/FreeCager
DIR="$PWD/tests/freecager_render/film_exr"
OUT="$(mktemp -d)"
mkdir "$OUT/hdr" "$OUT/png"
"$ENGINE" --path "$DIR" --audio-driver Dummy --fixed-fps 24 --write-movie "$OUT/hdr/shot.exr" --quit-after 12 -- --capture-control="$OUT/hdr"
"$ENGINE" --path "$DIR" --audio-driver Dummy --fixed-fps 24 --write-movie "$OUT/png/shot.png" --quit-after 12
python3 "$DIR/verify.py" "$OUT/hdr" "$OUT/png"
```

The Python check reads the vendor-independent EXR header and decodes each selected RGBA float frame with FFmpeg (without an SDR color or alpha conversion). It compares pixels directly against the renderer's own pre-encoding viewport readback and checks motion, chromaticities, the playback rate on all 12 frames, channel types, output format, and WAV timebase/content. Color chips include distinct values above 1.0; a preview that clamps them is not the master.

With Movie Maker enabled, `--fixed-fps 0` is invalid, and 29 FPS is refused for a 48 kHz EXR/WAV run (not a whole audio block). A project without HDR 2D fails clearly. Rerunning the exact same EXR stem must fail without modifying those outputs. Standard PNG/WAV does not inherit the EXR-specific existence or audio-rate restrictions. If an output drive becomes unavailable mid-shot, completed frames may remain; use a new stem for another take.

For the user workflow open Project Settings → Editor → Movie Writer → Movie File, select an unused stem ending in .exr, enable Rendering → Viewport → HDR 2D, enable Movie Maker via the toolbar and play normally. This preserves current project shading, lighting, tonemapping and other authored output. Export is not a request for a changed real-time graphics preset or multi-sampling each film frame.
