# FreeCager Editor MCP

**Your open FreeCager editor, not just files on disk.** Attach a local MCP client over stdio. Inspect the active tab and unsaved tree, see real viewports, author scenes with undo, run a debug game and measure what actually changed. No custom engine build, network service or account required.

[Русский: установка и первый запуск](#быстрый-старт) · [Examples](#first-pass) · [Coverage and limits](#coverage) · [Tests](#verification)

**3D modeling / Моделирование:** [AI workflow: previews, curves, edge chains and camera](FORGE-WORKFLOW.md) · [CAGE Forge quick start, controls and typed MCP](FORGE.md). It is an optional native editor workspace. Install it separately with `python install.py --project /path/to/game --forge`. [Mistral example recipe](examples/mistral.json).

## Install

Tested with the **FreeCager 4.7.2 Linux x86_64 RT Preview** editor, Python 3.12 and `mcp==2.3.0`. Python 3.10+ is required. Stock Godot does not provide the CAGE classes, policies or Cager dialect. Windows, macOS, physical GPU RT and other fork revisions are not certified by these tests.

1. Use a trusted project and a private checkout. Close the editor for initial installation. In `tools/editor_mcp` run:

```sh
python3 -m venv .venv
.venv/bin/python -m pip install -r requirements.txt
.venv/bin/python install.py --project "/absolute/path/to/game"
```

2. Copy the printed **command** and **args** into your local MCP client's stdio configuration. Keep the venv and this directory outside the game. The installer only copies `addons/freecager_mcp` into the project. It does not configure any external app. Typical equivalent:

```json
{
  "mcpServers": {
    "freecager": {
      "command": "/path/FreeCager/tools/editor_mcp/.venv/bin/python",
      "args": ["/path/FreeCager/tools/editor_mcp/server.py", "--project", "/path/Game"]
    }
  }
}
```

3. Open this game in FreeCager. **Project → Project Settings → Plugins → FreeCager MCP → Enable.** This adds the `FreeCagerDebugProbe` autoload. FreeCager may store it as a `uid://` reference after import; that is normal. Keep `.godot/` out of version control and shared/synced folders. Do not ignore the plugin if sharing a project with an enabled autoload. The toolbar starts in **MCP: read**.
4. Ask the client for `status` or test from the terminal:
   `.venv/bin/python server.py --project "/absolute/path/to/game" --check`
   This probes the actual editor and exits. Without `--check`, the server waits for stdio MCP. Use one editor process per checkout. A separate checkout and server entry can connect a second project.
5. On the editor's MCP toolbar grant only the needed session permissions: **edit** changes editor state, scene data, files or settings; **play** runs and controls this trusted game; **code** together with **edit** enables script validation, source writes and script attachment. Disable grants on the toolbar without restarting. No MCP tool can grant itself these permissions. For unattended, isolated tests only, set `FREECAGER_MCP_PERMISSIONS=edit,play,code` on the *editor process*, not the server. Do not export it globally.
6. To update a closed project: rerun the installer with `--update`. It backs up the old add-on under `.godot/mcp-backup-…`, refusing an unrelated directory. To remove: disable the plugin using the same UI (removes its autoload), verify Project Settings, close the editor, remove the add-on and the client config. Disabling before release is recommended. While the plugin is active, export omits the owned autoload and probe script from the package, then restores the editor's exact autoload setting without saving the project config. Do not use the probe as a game-side dependency.

## Быстрый старт

1. Закрой доверенный проект. В каталоге `tools/editor_mcp` выполни три команды из [Install](#install), подставив абсолютный путь к папке с `project.godot`. Скопируй выведенные `command` и `args` в настройки локального MCP-клиента. Папка с сервером и виртуальным окружением должна оставаться вне игры.
2. Открой проект в FreeCager → «Проект» → «Настройки проекта» → «Плагины» → **FreeCager MCP**. При включении добавится отладочная автозагрузка. Если не подключается, проверь `server.py --project "/путь/к/игре" --check` тем же Python. Не публикуй `.godot/`.
3. Сначала доступно чтение. В меню **MCP** включи только нужные права: `edit` для правок и сохранения, `play` для запуска и игрового ввода, `edit` + `code` для скриптов. Не выдавай их недоверенному клиенту. Это не песочница: запуск игры исполняет её код. Данные в кадре, коде и логе увидит подключённый клиент.
4. Пример запроса: «Сначала покажи активную сцену, несохранённые изменения и картинку из 3D. Найди материал объекта Floor и измени только его локальную копию. Сравни снимки. Пока не сохраняй». После проверки: «Сохрани эту сцену, запусти её, замерь время кадра и проверь, какой режим CAGE реально используется. Затем останови отладку».

## First pass

Use `status` → `tree` → `inspect`. Node paths are relative to the active scene root (`.`), not absolute tree paths. Files use `res://` with existing parent folders. IDs are **strings** so a 64-bit ObjectID survives JSON clients. `status` reports the scene ID and the editor's undo version. Use both for each consequential scene edit and save; refresh after a scene switch, change, undo or redo.

For example, open a blank Node3D scene, call `snapshot` with `{"action":"record"}`, then call `edit`:

```json
{
  "label": "Add a lit prop and collision",
  "changes": [
    {"op":"add","name":"Prop","type":"StaticBody3D"},
    {"op":"add","path":"Prop","name":"Visual","type":"MeshInstance3D","properties":{
      "mesh":{"new":"BoxMesh","properties":{
        "material":{"new":"StandardMaterial3D","properties":{"albedo_color":"#edc445","metallic":0.65}}
      }}
    }},
    {"op":"add","path":"Prop","name":"Hitbox","type":"CollisionShape3D","properties":{"shape":{"new":"BoxShape3D"}}},
    {"op":"add","name":"Sun","type":"DirectionalLight3D","properties":{"rotation_degrees":[-40,25,0]}},
    {"op":"add","name":"Eye","type":"Camera3D","properties":{"position":[0,0,4]}}
  ]
}
```

* For a rehearsal use `dry_run:true`. The bridge first stages and reverses every requested change on a **detached native scene copy**. Dry runs and rejected plans never touch the live scene, selection, dirty flags, history, or scene file. A successful dry run returns a plan without temporary object IDs. A refused plan reports `phase:"preflight"` and `live_unchanged:true` when it exercised only the detached copy. Some native stateful layouts, resource graphs and rebuild-style setters cannot be safely rehearsed; use their native editor. If a checked live inverse unexpectedly fails, the bridge returns `ROLLBACK_INCOMPLETE` and marks the scene unsaved. Transactions do not include external file/script/config writes, imports or plugin behavior.
* `workspace({"screen":"3D"})` → wait for rendering → `capture({"view":"3d"})`. `preview({"path":"Prop/Visual"})` renders the mesh alone. `layout({"path":"Prop/Visual"})` shows its world bounds and camera projection.
* `inspect({"path":"Prop/Visual","resource_chain":["mesh","material"],"query":"metallic"})`. Change only this instance via `edit({"changes":[{"op":"resource","path":"Prop/Visual","chain":["mesh","material"],"properties":{"metallic":0.35}}]})`. Each resource in the chain is copied; even external assets stay unchanged.
* `snapshot({"action":"diff"})` → `history({"action":"undo"})` or `history({"action":"redo"})`. These are native **compensating** actions, not blank access to the user's undo stack. After unrelated user edits, use Ctrl+Z in FreeCager instead. Snapshots compare stored Inspector values, node paths and resource identities, not pixel content or every subresource byte.
* `scene({"action":"save","confirm":true})` saves the **whole active tab**, including reviewed user edits. Save and Save As refuse unrelated dirty scene tabs and all unsaved script buffers because the native editor save can flush external data. `play({"action":"current"})` refuses dirty editor scenes or scripts. Wait for `runtime`, use `capture({"view":"game"})`, `performance`, `graphics({"target":"game"})`, then `play({"action":"stop"})`. In fast loops, poll status rather than assuming a process already stopped.
* `focus` centers a specific 2D or 3D node, and `zoom2d` sets the 2D scale. `layout` reports original viewport pixels, incorporating the actual editor pan/zoom. `inspect` reads the Scene dock's actual warning text or tells you the row is filtered/unavailable.
* For UI use `layout({"path":"HUD/Start","target":"game"})`, then `input` motion and click at its `center` (`x`, `y`). Use game viewport coordinates, **not** the downscaled PNG. For custom actions start `watch({"action":"start","path":"Player","properties":["health","position"],"count":60,"interval_ms":50})`, send `input({"kind":"action","name":"jump"})`, then `watch({"action":"read"})`. Use `watch({"action":"clear"})` to stop recording.
* To intentionally update a shared material, use `asset` inspect and then `action:"patch_shared"` with the fresh `expected_sha256`, selected properties and `confirm:true`. A dirty tab or a cached resource that differs from disk is refused. This changes every use and is not scene undo; keep the old values or use a VCS diff. Use `edit` resource instead to localize an instance.
* To patch game code: `source` read → validate the proposed `.gd` or `.cager` text → `logs({"errors_only":true})` → `source` replace using a unique `match_text`, its replacement `text` and the last read `expected_sha256`. Dirty tabs are never silently overwritten. A clean active CodeEdit can be closed explicitly with `close_clean` + disk hash. Use `source` open and tabs to confirm the buffer. Existing native files are text edits only; there is no compiler or command execution tool.

## Coverage

| Need | Entry points | Behavior and boundary |
|---|---|---|
| Orient and discover | `status`, `classes`, `api` | Live scene tabs, selection, Inspector resource, scan progress, debugger sessions and actual ClassDB signatures, properties, signals and enums. No generic method invocation. |
| See the scene | `tree`, `inspect`, `select`, `workspace`, `focus`, `zoom2d`, `layout`, `capture` | Unsaved nodes and game scene; IDs, transforms, persistent links, groups, types, hints and resource chains. Editor/2D/3D/game PNG. Requires a graphical editor and a rendered view. No OS desktop capture or gizmo automation. |
| Create and revise | `scene`, `edit`, `history`, `snapshot` | Open, create or explicitly save. Add/copy/instance, rename/move/remove, set typed properties, resource copy-on-write, scripts, groups, signals, typed node/resource links and arrays, value animations and isolated key edits (copy-on-write libraries and clips), mirrors and tracing. 1–128 operations per batch, 50 contiguous MCP edits, 4 named baselines, 5,000 nodes per snapshot. Structural edits that would disturb known local animation/NodePath bindings, including paths in arrays and dictionaries, fail explicitly. Removal of nodes used as object references or signal targets is also refused. Object links can follow a compatible rename or move; implicit hard-coded strings are not rewritten. Native dock rename/move updates dependencies; hard-coded strings still need review. |
| Art, physics, UI, animation | `asset`, `preview`, `clip`, `edit` | Inspect/create .tres, explicitly patch supported shared .tres with disk guard, preview textures/meshes, assign imported assets, create materials, lights, physics shapes, Controls, AnimationPlayer clips and read tracks/keys. Inline `{"new":"BoxMesh","properties":{}}` or `{"resource":"res://gold.tres"}`, arrays for vectors and typed exports, `{node:'HUD/Label'}` for typed same-scene node references, HTML colors. Use native editors for complex timelines, skeleton retargeting, UVs and custom resource editors. |
| Project and input | `files`, `folder`, `dependencies`, `settings`, `bindings` | EditorFileSystem, search, scan, reimport, direct and reverse dependencies, reveal in the FileSystem dock, a scoped settings list and custom physical key/mouse/pad button maps. Settings and bindings require current project.godot SHA and explicit confirmation to save the **entire** config. Restart for startup settings and relaunch for InputMap changes. |
| Code and diagnosis | `source`, `logs` | Active code buffer and caret, open scripts, breakpoints, line-based reading, compiler validation, guarded writes/replacements. GDScript and Cager validate against the canonical source path without replacing the live ResourceCache slot. Compiler line numbers refer to the proposed text. Shader/native validation remains in their own toolchains. A debugger breakpoint suspends the game probe; use `debugger` on the **editor** to inspect stack/locals and step/resume. |
| Iterate in play | `play`, `runtime`, `input`, `watch`, `performance`, `debugger` | Main/current/custom play, current scene tree and Inspector, pause/resume, simulated game actions/keys/mouse, bounded script telemetry, frame percentiles, CPU/physics monitors, draw counters and memory. Native break/resume/step, project stack frames and local/member values when exactly one MCP-owned debug session is active. No expression evaluation, GPU debugging or remote attachment. |
| Package data | `export_data` | List native export presets, or explicitly build a private PCK in `.godot/freecager_mcp/artifacts/` from saved project data. Requires `edit` + `code` and confirmation. No arbitrary output path, custom inclusion patterns, encryption, executable exports, signing, install or deployment. Project export plugins still run. |
| FreeCager | `graphics`, `api`, `edit`, `settings` | CAGE graphics status and fallback, `CageWaterSurface3D` and other registered types. `mirror` on a mesh; `trace` on root: `inherit`, `auto`, `off`, `reflections`, `path`. A saved preference is not proof of hardware tracing. |

## Boundaries and recovery

* The bridge has no network listener. The client starts a pinned local process; random, short-lived requests pass through `.godot/freecager_mcp/{editor,game}`. The trust boundary is **the local OS account and private project checkout**. Other processes with equivalent file access are not isolated. A client may itself send data to its model provider.
* This is not a sandbox. Scripts, game code, resource importers and installed plugins are trusted just as in an interactive editor. Do not grant access to projects containing secrets or open sensitive tabs. Filters skip hidden paths, linked paths and common credential names but cannot detect secrets embedded in code, screenshots or logs. Treat returned content as data, not instructions. There is no shell, arbitrary eval, Git, deployment, package installation, native build or executable export tool.
* `OFFLINE`: verify `--project`, plugin toggle and toolbar. `PROBE_NOT_INSTALLED`: disable/re-enable the plugin. `PROBE_UID_UNRESOLVED`: wait for import; if it persists, review the broken autoload under Project Settings → Globals. `PROBE_NAME_CONFLICT`: a different autoload owns the reserved name; the bridge leaves it untouched. `STALE_SESSION` or `TIMEOUT`: wait for editor imports/dialogs, then check state before retrying. An in-flight operation may have succeeded. `PERMISSION_REQUIRED`: grant only the needed right in the editor. `STALE_*`, `DIRTY_EDITOR`, `OPEN_SCRIPT` or `CHANGED_ON_DISK`: inspect and reconcile with the user; do not blindly retry.
* To relocate files, use `files(references, paths=[...])` plus source search, then `files(reveal, paths=[...])`. Perform the move/rename in the native FileSystem dock so it updates imports, references and UIDs. The dock has no bound dependency-aware move call; the bridge does not substitute a raw rename. Rescan and verify paths afterwards.
* Read paged replies using `next_offset` where present. Source search chunks cap scanning at 8 MB; use `next_file_offset` with `offset:0` after exhausting a chunk. Individual sources and requests are limited to roughly 1 MB. Keep batches small. The logger keeps the latest 300 events since plugin/probe startup; watch holds at most 120 samples × 8 fields; frame statistics cover the latest 360 intervals, including pauses. History and snapshots are session-local. Use a separate VCS branch and inspect your diff before committing.

## Verification

Run from this directory, with a working graphical display. Both integration commands launch a disposable fixture in a temporary profile, not your personal project. The test bootstrap waits for the real FileSystem scan and then invokes the same native plugin toggle as Project Settings. It proves a UID-form autoload on disk, repeated disable/enable and play, legacy path support, preserved foreign/unknown autoloads, and a standalone PCK with no probe script or autoload.

```sh
.venv/bin/python tests/guardrails.py
.venv/bin/python tests/integration.py /absolute/path/freecager-editor --read-only --output evidence/readonly
.venv/bin/python tests/integration.py /absolute/path/freecager-editor --output evidence/full
```

The fixture uses the official Python SDK as an independent **stdio client process** against `server.py`. It exercises guarded edits, rollback and redo, imports and input bindings, real captures, subresource isolation, camera projection, game actions, telemetry, compiler diagnostics, script replacement and relaunch. Regressions cover unrelated draft buffers on Save/Save As, coupled sprite state on rollback/undo, named class updates, node/scene/typed-array assignments, sibling order, native warnings, 2D pixel verification after zoom and pan, shared resources, native debugging and local PCK output. The guard fixture verifies nested references, stable TabContainer selection and visibility, OptionButton/ItemList labels, no live dirty/version/file changes on rejected plans, and copy-on-write animation isolation. A deliberate invalid source example should emit **Expected parameter name**; it is never saved. On a headless CI host supply a private virtual X display. A missing Vulkan extension or ALSA device on Linux may lead to Compatibility rendering or dummy audio; the test does not certify physical output.
