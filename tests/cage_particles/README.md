# Particle distribution regression

Run an editor or debug binary on a windowed Forward+ Vulkan device:
`freecager --path tests/cage_particles --fixed-fps 30`.
For a raster software Vulkan reference use `-- --allow-software-lab` if required by the fork. Set
`PARTICLE_PROOF_DIR` to an existing directory to save native CPU and GPU particle renders.
The `--baseline` user argument samples the unmodified Sphere (works on the old binary).
Match camera, resolution, fixed timestep and seed across runs.

Uniform Sphere is opt-in. The original modes keep their numeric IDs and original radial distribution.
Use Emission Shape → Uniform Sphere on CPUParticles3D or ParticleProcessMaterial, or Uniform Sphere
(Disk) on CPUParticles2D. In 3D the expected fraction inside r/2 is 1/8; in a disk it is 1/4.
The GPU image histogram measures the projection, not the three-dimensional volume.
For a project compatible with stock Godot, check `ClassDB.class_has_integer_constant` before selecting this mode.
