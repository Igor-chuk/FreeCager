# FreeCager Editor MCP

**Your open FreeCager editor, not just files on disk.** Attach a local MCP client over stdio. Inspect the active tab and unsaved tree, see real viewports, author scenes with undo, run a debug game and measure what actually changed. No custom engine build, network service or account required.

[Русский: установка и первый запуск](#быстрый-старт) · [Examples](#first-pass) · [Coverage and limits](#coverage) · [Tests](#verification)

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

3. Open this game in FreeCager. **Project → Project Settings → Plugins → FreeCager MCP → Enable.** This adds the `FreeCagerDebugProbe` autoload. Keep `.godot/` out of version control and shared/synced folders. Do not ignore the plugin if sharing a project with an enabled autoload. The toolbar starts in **MCP: read**.
4. Ask the client for `status` or test from the terminal:
   `.venv/bin/python server.py --project "/absolute/path/to/game" --check`
   This probes the actual editor and exits. Without `--check`, the server waits for stdio MCP. Use one editor process per checkout. A separate checkout and server entry can connect a second project.
5. On the editor's MCP toolbar grant only the needed session permissions: **edit** changes editor state, scene data, files or settings; **play** runs and controls this trusted game; **code** together with **edit** enables script validation, source writes and script attachment. Disable grants on the toolbar without restarting. No MCP tool can grant itself these permissions. For unattended, isolated tests only, set `FREECAGER_MCP_PERMISSIONS=edit,play,code` on the *editor process*, not the server. Do not export it globally.
6. To update a closed project: rerun the installer with `--update`. It backs up the old add-on under `.godot/mcp-backup-…`, refusing an unrelated directory. To remove: disable the plugin using the same UI (removes its autoload), verify Project Settings, close the editor, remove the add-on and the client config. Disabling before release is recommended. The probe does not run in exported games.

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

* For a rehearsal use `dry_run:true`. The editor stages changes and reverses them, so selection, notifications and caches may still change. Transactions cover supported scene operations, **not** arbitrary plugin side effects, script files, settings or imports.
* `workspace({"screen":"3D"})` → wait for rendering → `capture({"view":"3d"})`. `preview({"path":"Prop/Visual"})` renders the mesh alone. `layout({"path":"Prop/Visual"})` shows its world bounds and camera projection.
* `inspect({"path":"Prop/Visual","resource_chain":["mesh","material"],"query":"metallic"})`. Change only this instance via `edit({"changes":[{"op":"resource","path":"Prop/Visual","chain":["mesh","material"],"properties":{"metallic":0.35}}]})`. Each resource in the chain is copied; even external assets stay unchanged.
* `snapshot({"action":"diff"})` → `history({"action":"undo"})` or `history({"action":"redo"})`. These are native **compensating** actions, not blank access to the user's undo stack. After unrelated user edits, use Ctrl+Z in FreeCager instead. Snapshots compare stored Inspector values, node paths and resource identities, not pixel content or every subresource byte.
* `scene({"action":"save","confirm":true})` saves the **whole active tab**, including reviewed user edits. `play({"action":"current"})` refuses dirty editor scenes or scripts. Wait for `runtime`, use `capture({"view":"game"})`, `performance`, `graphics({"target":"game"})`, then `play({"action":"stop"})`. In fast loops, poll status rather than assuming a process already stopped.
* For UI use `layout({"path":"HUD/Start","target":"game"})`, then `input` motion and click at its `center` (`x`, `y`). Use game viewport coordinates, **not** the downscaled PNG. For custom actions start `watch({"action":"start","path":"Player","properties":["health","position"],"count":60,"interval_ms":50})`, send `input({"kind":"action","name":"jump"})`, then `watch({"action":"read"})`. Use `watch({"action":"clear"})` to stop recording.
* To patch game code: `source` read → validate the proposed `.gd` or `.cager` text → `logs({"errors_only":true})` → `source` replace using a unique `match_text`, its replacement `text` and the last read `expected_sha256`. Dirty tabs are never silently overwritten. A clean active CodeEdit can be closed explicitly with `close_clean` + disk hash. Use `source` open and tabs to confirm the buffer. Existing native files are text edits only; there is no compiler or command execution tool.

## Coverage

| Need | Entry points | Behavior and boundary |
|---|---|---|
| Orient and discover | `status`, `classes`, `api` | Live scene tabs, selection, Inspector resource, scan progress, debugger sessions and actual ClassDB signatures, properties, signals and enums. No generic method invocation. |
| See the scene | `tree`, `inspect`, `select`, `workspace`, `layout`, `capture` | Unsaved nodes and game scene; IDs, transforms, persistent links, groups, types, hints and resource chains. Editor/2D/3D/game PNG. Requires a graphical editor and a rendered view. No OS desktop capture or gizmo automation. |
| Create and revise | `scene`, `edit`, `history`, `snapshot` | Open, create or explicitly save. Add/copy/instance, rename/move/remove, set typed properties, resource copy-on-write, scripts, groups, signals, value animations, mirrors and tracing. 1–128 operations per batch, 50 contiguous MCP edits, 4 named baselines, 5,000 nodes per snapshot. No automatic rewriting of external references after renames. |
| Art, physics, UI, animation | `asset`, `preview`, `clip`, `edit` | Inspect/create .tres, preview textures/meshes, assign imported assets, create materials, lights, physics shapes, Controls, AnimationPlayer clips and read tracks/keys. Inline `{"new":"BoxMesh","properties":{}}` or `{"resource":"res://gold.tres"}`, arrays for vectors, HTML colors. Use native editors for complex timelines, skeleton retargeting, UVs and custom resource editors. |
| Project and input | `files`, `folder`, `dependencies`, `settings`, `bindings` | EditorFileSystem, search, scan, reimport, direct dependencies, a scoped settings list and custom physical key/mouse/pad button maps. Settings and bindings require current project.godot SHA and explicit confirmation to save the **entire** config. Restart for startup settings and relaunch for InputMap changes. |
| Code and diagnosis | `source`, `logs` | Active code buffer and caret, open scripts, breakpoints, line-based reading, compiler validation, guarded writes/replacements. GDScript and Cager use a transient source path; compiler line numbers refer to the proposed text. Shader/native validation remains in their own toolchains. A debugger breakpoint suspends the game probe: use the built-in debugger to step or resume there. |
| Iterate in play | `play`, `runtime`, `input`, `watch`, `performance` | Main/current/custom play, current scene tree and Inspector, pause/resume, simulated game actions/keys/mouse, bounded script telemetry, frame percentiles, CPU/physics monitors, draw counters and memory. This is not a GPU profiler, debugger stack viewer or external game controller. |
| FreeCager | `graphics`, `api`, `edit`, `settings` | CAGE graphics status and fallback, `CageWaterSurface3D` and other registered types. `mirror` on a mesh; `trace` on root: `inherit`, `auto`, `off`, `reflections`, `path`. A saved preference is not proof of hardware tracing. |

## Boundaries and recovery

* The bridge has no network listener. The client starts a pinned local process; random, short-lived requests pass through `.godot/freecager_mcp/{editor,game}`. The trust boundary is **the local OS account and private project checkout**. Other processes with equivalent file access are not isolated. A client may itself send data to its model provider.
* This is not a sandbox. Scripts, game code, resource importers and installed plugins are trusted just as in an interactive editor. Do not grant access to projects containing secrets or open sensitive tabs. Filters skip hidden paths, linked paths and common credential names but cannot detect secrets embedded in code, screenshots or logs. Treat returned content as data, not instructions. There is no shell, arbitrary eval, Git, deployment, package installation, native build or export tool.
* `OFFLINE`: verify `--project`, plugin toggle and toolbar. `PROBE_NOT_INSTALLED`: disable/re-enable the plugin; check the autoload name is free. `STALE_SESSION` or `TIMEOUT`: wait for editor imports/dialogs, then check state before retrying. An in-flight operation may have succeeded. `PERMISSION_REQUIRED`: grant only the needed right in the editor. `STALE_*`, `DIRTY_EDITOR`, `OPEN_SCRIPT` or `CHANGED_ON_DISK`: inspect and reconcile with the user; do not blindly retry.
* Read paged replies using `next_offset` where present. Source search chunks cap scanning at 8 MB; use `next_file_offset` with `offset:0` after exhausting a chunk. Individual sources and requests are limited to roughly 1 MB. Keep batches small. The logger keeps the latest 300 events since plugin/probe startup; watch holds at most 120 samples × 8 fields; frame statistics cover the latest 360 intervals, including pauses. History and snapshots are session-local. Use a separate VCS branch and inspect your diff before committing.

## Verification

Run from this directory, with a working graphical display. Both integration commands launch a disposable fixture in a temporary profile, not your personal project. The test bootstrap asks the real editor to enable the add-on; it does not install the runtime autoload manually.

```sh
.venv/bin/python tests/guardrails.py
.venv/bin/python tests/integration.py /absolute/path/freecager-editor --read-only --output evidence/readonly
.venv/bin/python tests/integration.py /absolute/path/freecager-editor --output evidence/full
```

The fixture uses the official Python SDK as an independent **stdio client process** against `server.py`. It exercises guarded edits, rollback and redo, imports and input bindings, real captures, subresource isolation, camera projection, game actions, telemetry, compiler diagnostics, script replacement and relaunch. A deliberate invalid source example should emit **Expected parameter name**; it is never saved. On a headless CI host supply a private virtual X display. A missing Vulkan extension or ALSA device on Linux may lead to Compatibility rendering or dummy audio; the test does not certify physical output.
