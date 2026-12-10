# RT Preview screenshots · Скриншоты RT Preview

Two editable [CAGE Studio scenes](../cage-studio/project.godot), captured directly from the viewport as lossless **1920 × 1080** PNGs. Each pair keeps the same camera and scene setup; only the reflection mode changes.

Две редактируемые демосцены: в каждой паре одна и та же камера и настройки сцены. Меняется только режим отражений.

| Scene / Сцена | Raster / Растр | Mirrors only / Только отражения |
| --- | --- | --- |
| [Cartographer’s Workshop / Мастерская картографа](../cage-studio/chart_room.tscn) — the tabletop ship and lamp appear in the mirror | [![Workshop in raster mode](chart-room-raster.png)](chart-room-raster.png) | [![Workshop with the ship and lamp reflected](chart-room-mirrors.png)](chart-room-mirrors.png) |
| [Lantern Quay / Фонарная пристань](../cage-studio/waterfront.tscn) — the water reflects the pier and lighthouse, with the **Harbor ripple** wave preset | [![Quay in raster mode](lantern-quay-raster.png)](lantern-quay-raster.png) | [![Quay with reflections distorted by the water](lantern-quay-mirrors.png)](lantern-quay-mirrors.png) |
| Lantern Quay · Beacon off screen / Маяк вне кадра — the beacon leaves the direct view but remains visible in the water | [![Off-screen beacon raster control](lantern-quay-offscreen-raster.png)](lantern-quay-offscreen-raster.png) | [![Off-screen beacon visible in the water reflection](lantern-quay-offscreen-mirrors.png)](lantern-quay-offscreen-mirrors.png) |

**Global path tracing / Трассировка путей:** [Workshop with scene-wide tracing](chart-room-path.png) from the same camera as the raster and mirror pair. The hybrid pass traces indirect lighting for supported scene geometry, not only the mirror.

### Capture provenance / Как снято

- **Scenes:** [rt-runtime/latest-preview at `af58430`](https://github.com/Igor-chuk/FreeCager/tree/af584305de63dc800da83e2f8e994a5b7b58c5ef/examples/cage-studio). **Executable:** published [`rt-preview.1` Linux editor](https://github.com/Igor-chuk/FreeCager/releases/tag/rt-preview.1), whose version reports `5cd3e6033` and whose release notes identify the additional unindexed-mesh fix from `4dc448028`. This is not a build of the screenshot source revision.
- **Renderer:** Forward+ / Vulkan with Mesa lavapipe (llvmpipe), explicitly enabled as a software lab. The runtime confirmed composited mirror/water output: Workshop `software_vulkan_path_view` at 1280 × 720 internal tracing; Quay `software_cage_compute_path_view` at 960 × 540 internal tracing. Workshop scene-wide path tracing used `software_cage_compute_path_view` at 1280 × 720, with a maximum of three bounces. Quay wave phase is fixed at 1.35 radians in both captures.
- These are visual demonstrations, not tests of hardware RT, frame rate or the newer particle-emission changes. Это визуальная демонстрация, а не проверка аппаратного RT, FPS или более поздних изменений эмиттеров.
