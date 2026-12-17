# Opaque per-vertex color and emissive parity

With a windowed Vulkan FreeCager build run this project through
`--script res://probe.gd --fixed-fps 24 --resolution 320x180`. Provide an
existing `CAGE_PROOF` directory to save direct and reflected images.
The test moves independent swatches from off-camera to direct raster view and
checks the same opaque standard-material colors, interpolation, repeat/clamp
and ADD/MULTIPLY semantics. On CPU Vulkan append
`-- --allow-software-lab --cage-force-compute-rt`.
Opaque RGB8 vertex tint is supported. Alpha, normal maps, textured emission
and unsupported materials do not enter this particular snapshot.
