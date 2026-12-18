# CAGE Forge • моделирование прямо в FreeCager

[Forge Motion и Field Notes: анимация и IK, сопряжения, разлом многослойной обшивки, частицы, свет, экспорт](FORGE-MOTION.md).

[Рабочий цикл: черновой PNG, кривые, цепочки фасок, камера и проверка стыков](FORGE-WORKFLOW.md).

[Новые инструменты и пример Cinder: сечения, кривые, фаски, нормали, PBR-карты и Softbox](FORGE-QUALITY.md). Для редактируемой модели используйте **Recipe → [cinder.json](examples/cinder.json)**; в режиме Part откройте **Path…** для Cowl__Shell или Controls__Lever.

[Forge refinement: larger workspace, native Render and Vanta example](FORGE-REFINEMENT.md).

Forge — встроенная рабочая область на нативном EditorPlugin API (GDScript), **не** замена рендера, отдельный C++-форк или внешняя программа. Для человека достаточно одной папки плагина. Python, MCP, внешний DCC и сетевой сервис не нужны. Нейросеть подключается по желанию через существующий локальный Editor MCP.

## Попробовать за минуту

1. Закрой редактор. Скопируй папку [addons/cage_forge](addons/cage_forge) в `addons` своего доверенного проекта. Либо выполни в каталоге `tools/editor_mcp`:

   `python install.py --project /path/to/game --forge`
2. Открой проект в FreeCager, включи **Project Settings → Plugins → CAGE Forge**. Создай 3D-сцену с корнем Node3D или открой существующую. Перейди на вкладку **Forge** рядом с 3D.
3. **+ Box** создаст первую модель. Наведи курсор на неё, нажми **2**, щёлкни по грани. **I**, затем **E** создают внутреннюю площадку и выступ. Выбери **oxide → Paint**. **Ctrl+Z** отменяет последнее действие. Геометрия уже лежит в сцене: переключись на 3D.
4. Для готового примера скопируй [mistral.json](examples/mistral.json) в проект. **Recipe** → выбери JSON. Это статический курьерский ховербайк, не симулятор. За один шаг появится редактируемая модель из 127 деталей. В **Side** выбери седло Saddle или хвост TailCowl, нажми **F**, поменяй цвет. Для чистого кадра нажми **H**.
5. Сохрани сцену **Ctrl+S**: внутри ресурса останутся полигоны, названия деталей и раскраска. **GLB ↗** создаёт новый файл, проверяя его повторным импортом. GLB — переносимый ассет, **не** исходник для повторного редактирования в Forge. Обычная игра показывает сохранённый ArrayMesh и без плагина.

### Управление

| Действие | Как |
|---|---|
| Обзор | ПКМ или средняя кнопка — вращать, Shift + ПКМ — сдвигать, колесо — масштаб. Studio — перспектива, Front / Side / Rear / Top — ортографические виды. F кадрирует деталь. |
| Выделение | 1 — целая деталь, 2 — грань, 3 — ребро, 4 — вершина. Щёлкни по видимой поверхности; в режиме ребра/вершины берётся ближайшее на выбранной грани. Список справа позволяет выбрать и скрытую деталь. |
| Точная правка | Перетащи ЛКМ. Snap округляет смещение к указанному шагу, Shift временно отключает привязку. X/Y/Z ограничивают ось, повторное нажатие снимает ограничение. Esc отменяет жест до отпускания. Сбоку Move ± на шаг, Rotate ±15°, Scale ×1.1 или обратно по выбранной оси. |
| Форма | I — внутренний контур, E — выступ наружу, B — фаска отдельного выпуклого ребра. Число справа внизу — шаг и расстояние, для I — доля, например 0.2. Если фаска пропадает в соседнем углу, уменьши шаг. |
| Новые профили | 1 → Path… на Rail loft: Curve steps и прямые участки. 3 → Fillet… на выбранном ребре: внутренняя фаска на цепочке с предпросмотром. |
| Сборка | + Cyl. — цилиндр вдоль X, + Hull — профильный корпус. D — копия рядом. Mirror — отражённая копия относительно нуля выбранной оси. Для симметрии сначала смести деталь от центра. **Delete part** / Delete удаляет целую деталь только в режиме Part (1), отменяется через Ctrl+Z. В компонентных режимах Delete ничего не удаляет; последнюю деталь можно убрать, удалив ноду сцены. |
| Цвет и референс | Paint — материал активной грани в режиме Face, иначе всей детали. Ref — картинка из проекта поверх камеры, ◐ — показать/скрыть. Референс не сохраняется и не попадает в экспорт. Для совмещения используй ортографию, зум и панорамирование. |

Работай с обычной **локальной** 3D-сценой. Один документ — прямой дочерний MeshInstance3D с именем-идентификатором, локальная геометрия и ArrayMesh с метаданными. Преобразования самой ноды в сцене не запекаются в GLB. Для новой модели используй New. При изменении общей геометрии создаётся новый ресурс; другая нода со старым ресурсом не должна поменяться. Ручная правка поверхностей в Inspector не является правкой полигонов Forge: при обнаружении расхождения операция отклоняется. Не удаляй метаданные и не редактируй их вручную.

## AI / local stdio quick start

For an AI-assisted project, run the [existing MCP installation](README.md#install) **in addition** to the Forge install above. To update a prior add-on, close the editor and add `--update` to that add-on’s install command; the previous copy is backed up under .godot. Enable both add-ons and grant **edit only** in the MCP toolbar of a trusted project. Never grant code or play for modeling alone. There is no listener or extra server for Forge.

1. Check `forge_capabilities()` for installed operation fields and examples. Call `forge_inspect({})`. Inspect scene_id, version, current selection, model list and bounds. If the user already selected a part, inspect that exact part for vertex IDs, face loops, centers, finishes and normals. Page with offset/limit. Coordinates are local units. Faces use right-handed mathematical CCW; conversion to Godot’s clockwise front winding happens when baking the mesh.
2. Build the batch below; substitute the actual scene_id and version. The default is **dry run**. For an existing model omit create, and pass source_id from inspection to reject a swapped mesh even if the scene version happens to match.

~~~json
{
  "model": "Pod", "create": true, "scene_id": "<current>", "version": 1,
  "operations": [
    {"op":"box","part":"Core","size":[2,1,1],"chamfer":0.23,"finish":"graphite"},
    {"op":"extrude","part":"Core","face":1,"distance":0.18,"inset":0.3,"finish":"steel"},
    {"op":"finish","part":"Core","face":1,"finish":"ice"},
    {"op":"box","part":"Rail","size":[1.45,0.07,0.08],"at":[0,-0.18,0.51],"finish":"bronze"},
    {"op":"duplicate","part":"Rail","as":"RailL","mirror":"z"}
  ]
}
~~~

3. Pass the JSON to **forge_edit**. Check the preview and changed bounds. To commit, send the same arguments with **dry_run: false, confirm: true**. This is one native undo action; it does not save. Stop on STALE_SCENE, STALE_VERSION or STALE_MODEL and inspect again instead of replaying blindly. An invalid step reports a zero-based failed_index without editing the live model.
4. **forge_view** with model, updated scene_id/version, view=Side, part=Core, face=1 selects the same feature the human can continue editing. Wait for a rendered frame. **forge_capture** returns the visible studio PNG; **capture(view=editor)** also shows UI, selection guides and reference overlay. **history** only reverses contiguous MCP edits, never a later manual edit. Native Undo/Redo remains available in the editor.
5. **forge_export** with model, current scene_id/version, source_id, path=res://Pod.glb and confirm=true writes a new project-local GLB only after an in-memory reimport checks counts, winding, normals, UVs and bounds. Use **scene(action=save, confirm=true)** separately when the user has authorized saving the current scene. Sharing an exported asset doesn't require sharing the source project.

### Recipe and geometry contract

A Recipe file is just the **operations array** above (not the enclosing tool call), under 256 KiB. No scripts, paths or additional assets. The same array works in forge_edit. Names: unique ASCII identifiers up to 48 characters. One closed indexed shell per part.

- **box**: size XYZ. **cylinder**: length along X, radius, sides 3–64. **loft**: 2–64 strictly increasing stations [X, Y, Z, half-height, half-depth]. A rectangular profile accepts chamfer, the fraction shaved from each Y/Z corner. For an elliptic loft specify sides instead. New shells optionally take rotate, at and finish. First two cap IDs are 0 (−X), 1 (+X) before rotations.
- **transform** accepts delta, positive scale and Euler rotate in degrees (YXZ). Default pivot is the component centroid. Specify one selector: face index, vertex index or edge [i,j]; omit all for the part. **duplicate** requires as; optional mirror x/y/z uses the model origin unless pivot is given. **finish** targets part or face. **delete** removes a part.
- **extrude** requires face and positive distance. Optional inset fraction narrows the cap. **inset** uses a fraction in (0,0.98]. Cap keeps its ID. **bevel** clips a supported convex edge or [connected chain](FORGE-WORKFLOW.md), optionally sampling an inward arc; width is the positive plane offset, not a fillet radius. Reinspect indices after cuts. Twisted quads may split into triangles.
- Each batch permits 1–128 operations. Limits per model: 256 parts, 768 evaluated shells, 65,536 vertices and 98,304 polygons; 16,384 vertices and 16,384 polygons per source part. Normals default to hard, UVs planar per face. Example presets: slate, graphite, steel, bronze, rubber, ceramic, oxide, teal, ice and signal. The last two emit light.
- This is a hard-surface kit, not a general DCC. No booleans, welding between parts, rigging, sculpting, arbitrary GLB-to-document reconstruction, subdivision, texture painting or UV atlas. Validation rejects malformed loops, open edges, zero area, inconsistent winding and inverted total volume. It does **not** solve arbitrary self-intersections, overlap between shells or manufacturing tolerances. Pilot on a copy of a trusted scene.

## Reproduce the checks

From this directory, set EDITOR to the absolute path of the FreeCager 4.7.2 editor binary. The headless tests use a throwaway project. The integration test opens an actual graphical editor three times. It needs Python with the pinned requirements, not Blender.

~~~sh
python tests/guardrails.py
tmp="$(mktemp -d)"
mkdir "$tmp/addons"
cp -R addons/cage_forge "$tmp/addons/"
cp tests/forge_kernel.gd tests/forge_load.gd "$tmp/"
printf 'config_version=5\n' > "$tmp/project.godot"
"$EDITOR" --headless --path "$tmp" --script res://forge_kernel.gd
"$EDITOR" --headless --path "$tmp" --script res://forge_load.gd
python tests/forge_editor.py "$EDITOR" --output evidence --recipe examples/mistral.json
~~~

For actual mouse/keyboard interleaving, add **--isolated-x11** to the last command **only on a disposable private X11 display**, default editor scale, at least 1364×992, xwininfo and libXtst installed. This sends real desktop input; never use it on a shared desktop. Otherwise the suite starts with MCP input instead. Keep output outside the checkout or untracked.

### Narrow comparison, not a Blender speed claim

Exercise: select the +Z side of a unit cube, make a tapered extrusion 0.2 units deep with a 0.62-wide oxide cap, then inset that cap by 5%. The GUI test creates/selects, MCP does the extrusion and paint in one confirmed batch after preview, then a person uses the I key on the cap. The test stores panel.json. To independently build the same shape using Blender BMesh and compare:

~~~sh
blender -b --factory-startup --python-exit-code 1 --python tests/forge_blender.py -- evidence/panel.json
~~~

The comparator is optional, test-only and outside the product. Blender 4.3.2 and Forge matched all **16 positions, 14 outward quad loops by vertex set, face normals and two finish assignments** (28 triangles) to the test tolerances. This checks geometry, not shader equivalence or artist speed. For the larger Mistral recipe, one measured warm Linux run took 76 ms to preview, 149 ms for the single 127-operation stdio commit and 179 ms for verified GLB export. These are individual round trips, not a benchmark distribution, and exclude writing the recipe, approval, editor startup and the subsequent filesystem import. No general speed or quality advantage over Blender was established.

| Verified on FreeCager 4.7.2 Linux x86_64, llvmpipe Compatibility | Not verified |
|---|---|
| Kernel geometry, winding and invalid batches; GLB round trip; installer guards | Windows, macOS, Vulkan, hardware RT and physical GPU performance |
| Real editor + stdio, XTest mouse/keys, native undo/redo, failed/stale batches, explicit consent and read-only refusals | Every keyboard layout/display scale and arbitrary imported scene hierarchies |
| Scene restart and re-edit, Mistral re-export (127 parts, 3,924 control vertices, 2,966 polygons, 7,340 triangles); existing editor MCP integration suite | General mesh repair, all third-party add-ons, an independent timed artist study |

### Transaction evaluation and draft previews

Forge uses one short-lived evaluation for planning, counts and mesh generation in an edit. A full input comparison covers nested geometry, the modifier stack, materials and shading. An edit does not depend on the result of a previous transaction. Run the editor with `-- --cage-forge-no-cache` to disable reuse. The cache stays out of mesh metadata, GLB, undo state and MCP replies.

For a proposed edit, `forge_edit` with `dry_run=true` also returns the sorted affected_parts, expanded_budget as [used, maximum] for each resource, and rt_material_limits for mapped and custom finishes. These describe the draft at authoring time. Runtime acceptance still depends on the active renderer, budgets and flags. Hover the report on the Bridge, Fillet or Rail preview to inspect the same data. The usual revision guard and confirmation still apply before committing.

The **Forge → Preview → Linked Drafts** editor setting opts into linked geometry for compatible offscreen snapshots. For an isolated process, pass `-- --cage-forge-linked-preview`. A stack of Array, Mirror and Polar on flat PBR shells can share one mesh per source part, with individual transforms and correctly reversed mirrored draws. Smooth normals, mapped surfaces and procedural shaders take the full mesh path. A draft still has to pass the complete expanded limits, including disabled modifier handling, before the preview can run. The saved mesh, selection and editing model, GLB export and Take still use the full bake. camera.linked_shells and camera.evaluation_hits are available on draft snapshots. Linked previews may increase draw calls. Leave them disabled until tested on the target device.

Run the additional tests from tools/editor_mcp with the editor path in EDITOR. Use a display for the two MCP suites. Each uses a disposable project and isolated editor preferences. The Python environment needs requirements.txt.

~~~bash
tmp=$(mktemp -d)
mkdir "$tmp/addons"
cp -R addons/cage_forge "$tmp/addons/"
cp tests/forge_cache.gd "$tmp/"
printf 'config_version=5\n' > "$tmp/project.godot"
"$EDITOR" --headless --path "$tmp" --script res://forge_cache.gd
python tests/forge_editor.py "$EDITOR" --output "$tmp/expanded" --recipe examples/mistral.json
python tests/forge_editor.py "$EDITOR" --output "$tmp/linked" --recipe examples/mistral.json --linked-drafts
~~~

Compare 00-modifiers.png and the Mistral captures. The headless benchmark reports microseconds for planning, summary, expansion and preparation of mesh resources for 96 shells. It excludes viewport drawing, creating nodes, editor I/O and MCP transport. The test visits every variant twice before taking ten interleaved samples. It also checks winding, invalidation, the budget guard and the fallback for unsupported materials.
