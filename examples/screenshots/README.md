# FreeCager screenshots · main

Real 1920×1080 viewport captures from the editable [CAGE Studio project](../cage-studio/project.godot). Open each PNG for the full, lossless frame.

| Scene | What to look for |
| --- | --- |
| [Cartographer’s Room — Standard raster](cartographers-room-raster.png) | The workshop’s authored lighting, wood grain, and material contrast in Forward+. The mirror is in its raster baseline with reflections disabled. |
| [Lantern Quay — Calm cove](lantern-quay-calm-cove.png) | The small, broad waves of the `CageWaterSurface3D` **Calm cove** preset. |
| [Lantern Quay — Choppy water](lantern-quay-choppy-water.png) | The **Choppy water** preset at the same camera, lighting, and wave phase as Calm cove; only the wave preset changed. |

[![Cartographer’s Room, standard raster](cartographers-room-raster.png)](cartographers-room-raster.png)

| Calm cove | Choppy water |
| --- | --- |
| [![Lantern Quay, Calm cove](lantern-quay-calm-cove.png)](lantern-quay-calm-cove.png) | [![Lantern Quay, Choppy water](lantern-quay-choppy-water.png)](lantern-quay-choppy-water.png) |

**Capture setup.** [FreeCager 0.0.1-beta.1 Linux x86_64](https://github.com/Igor-chuk/FreeCager/releases/tag/0.0.1-beta.1), built from `02f0a79108bb8e903403e965480852f840cef1e2` per the release's `BUILD-INFO.txt`; Forward+ Vulkan via Mesa 25.0.7 llvmpipe. These are raster previews, not hardware ray-tracing or performance evidence. Scene UI was hidden for capture; water phase was held at 1 radian using the scene node's wave controls.

**Как повторить.** Откройте проект выше. В комнате картографа нажмите **1** (растр). На Фонарной пристани выберите «Спокойный залив» или «Волнение»; не включайте «Маяк за кадром», чтобы ракурс не менялся.
