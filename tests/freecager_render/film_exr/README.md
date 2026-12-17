# OpenEXR Movie Maker fixture

A real FreeCager binary built with `module_tinyexr_enabled=yes`, a windowed renderer and FFmpeg with floating-point EXR decoding are required. The fixture contains moving lit 3D geometry, precise linear color chips and an authored one-second, non-looping test tone. The 12-frame capture ends before the sample can reach its tail; a loop seam cannot contribute unrelated playback discontinuities to the strict PCM comparison. It uses no external asset.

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

With Movie Maker enabled, `--fixed-fps 0` is invalid, and 29 FPS is refused for a 48 kHz EXR/WAV run (not a whole audio block). A project without HDR 2D fails clearly. A request for `shot.exr` creates `shot.frames/` containing the images and WAV. Rerunning the same EXR stem fails without changing those files. Recording an SDR take named `shot.png` puts the SDR files next to that directory, without touching it. An older flat OpenEXR recording (numbered EXRs beside its WAV) is protected too: choose a different PNG stem instead of overwriting its audio. Ordinary PNG-to-PNG recording retains its existing behavior and audio-rate compatibility. If recording fails after output starts, the sequence is explicitly reported as incomplete (with an INCOMPLETE.txt note when it can be written) and retained to protect all existing files. For a handled write error the writer checks the A/V boundary and trims its own WAV to the completed pairs. A trailing EXR may be incomplete and is deliberately retained; use only the completed prefix reported by Movie Maker. An abrupt process/OS crash is not a finalized take. Use a new stem for another take.

For the user workflow open Project Settings → Editor → Movie Writer → Movie File, select an unused stem ending in .exr, enable Rendering → Viewport → HDR 2D, enable Movie Maker via the toolbar and play normally. This preserves current project shading, lighting, tonemapping and other authored output. Export is not a request for a changed real-time graphics preset or multi-sampling each film frame.

Run the no-clobber regression from the same windowed environment with `python3 "$DIR/verify_no_clobber.py" "$ENGINE"`. It exercises the real Movie Maker path, including a file appearing between frames and two simultaneous recorders; it writes only into a fresh temporary directory.

Linux short-write regression: `python3 "$DIR/verify_short_write.py" "$ENGINE"`. It limits the movie process, not the system, and checks finalized paired length, retained incomplete outputs, and exact exit status.
