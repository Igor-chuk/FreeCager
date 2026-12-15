"""Launch a disposable fixture using the real editor, then drive it over stdio MCP."""

from __future__ import annotations

import argparse
import asyncio
import base64
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from mcp import ClientSession, StdioServerParameters, stdio_client

HERE = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("editor", type=Path)
parser.add_argument("--output", type=Path, default=Path("evidence"))
parser.add_argument("--read-only", action="store_true", help="Verify default permissions; no mutation or play grants")
opts = parser.parse_args()
out = opts.output.resolve()
out.mkdir(parents=True, exist_ok=True)


async def exercise(session, project):
    info = await session.initialize()
    print("MCP initialized:", info.server_info.name, info.protocol_version)
    tools = await session.list_tools()
    print("Tools:", [tool.name for tool in tools.tools])

    async def invoke(name, /, *, fail="", **args):
        reply = await session.call_tool(name, args)
        data = json.loads(reply.content[0].text)
        print(name, str(args)[:90], str(data)[:260], flush=True)
        if fail:
            assert reply.is_error and data["error"] == fail, data
        else:
            assert not reply.is_error, data
        if name in ("capture", "preview") and not fail:
            png = base64.b64decode(reply.content[1].data)
            assert png.startswith(b"\x89PNG") and len(png) > 70
            (out / (args.get("view", "preview") + ".png")).write_bytes(png)
        return data

    state = await invoke("status")
    assert state["root"] == "Lab" and state["rt"]["cage"] is not None, state
    if opts.read_only:
        assert not any(state["permissions"].values())
        await invoke("tree")
        await invoke("edit", changes=[{"op": "remove", "path": "Welcome"}], fail="PERMISSION_REQUIRED")
        await invoke("play", action="main", fail="PERMISSION_REQUIRED")
        await invoke("source", action="write", path="res://lab.gd", text="extends Node", fail="PERMISSION_REQUIRED")
        await invoke("workspace", screen="3D", fail="PERMISSION_REQUIRED")
        await invoke("scene", action="save", confirm=True, fail="PERMISSION_REQUIRED")
        return
    assert (await invoke("tree"))["total"] == 2
    hero = [{"op": "add", "name": "Hero", "type": "Sprite2D", "properties": {"hframes": 4, "frame": 3}}]
    await invoke("edit", changes=hero)
    await invoke("scene", action="save", confirm=True)
    await invoke("snapshot", action="record", name="before-frame")
    baseline = await invoke("status")
    disk = (project / "lab.tscn").read_bytes()
    clamp = {"op": "set", "path": "Hero", "properties": {"hframes": 1}}

    async def verify_frame(check_status=True):
        assert (await invoke("snapshot", action="diff", name="before-frame"))["total"] == 0
        values = {
            row["name"]: row["value"] for row in (await invoke("inspect", path="Hero", query="frame"))["properties"]
        }
        assert values["hframes"] == 4 and values["frame"] == 3, values
        state = await invoke("status")
        if check_status:
            assert state["version"] == baseline["version"] and not state["unsaved"], state
        assert (project / "lab.tscn").read_bytes() == disk

    await invoke("edit", changes=[clamp], dry_run=True)
    await verify_frame()
    await invoke("edit", changes=[clamp, {"op": "set", "properties": {"missing": 42}}], fail="INVALID_VALUE")
    await verify_frame()
    await invoke("edit", changes=[clamp])
    await invoke("history", action="undo")
    await verify_frame(False)
    await invoke("history", action="redo")
    assert (await invoke("snapshot", action="diff", name="before-frame"))["total"] >= 2
    await invoke("history", action="undo")
    await invoke("edit", changes=[{"op": "remove", "path": "Hero"}])
    await invoke("scene", action="save", confirm=True)
    state = await invoke("status")
    await invoke("inspect", path="Welcome", query="text")
    await invoke("classes", query="Cage")
    assert (await invoke("files", action="list"))["total"] >= 2
    assert (await invoke("inspect", path="Welcome"))["total"] > 0
    assert (await invoke("classes"))["total"] > 5
    assert (await invoke("settings"))["total"] > 5
    assert (await invoke("api", type="Button", section="signals", query="pressed"))["total"] >= 1
    assert (await invoke("api", type="Label", section="properties", query="text"))["total"] >= 1
    assert (await invoke("api", type="CageWaterSurface3D", section="methods"))["total"] >= 1
    await invoke("files", action="reimport", paths=["res://icon.svg"])
    await invoke("asset", action="inspect", path="res://icon.svg")
    await invoke("settings", query="rendering/cage/studio/")
    await invoke("source", action="tabs")
    await invoke("preview", path="res://icon.svg")
    await invoke("folder", path="res://../no", fail="INVALID_OR_EXISTING_FOLDER")
    await invoke("folder", path="res://levels")
    await asyncio.sleep(0.8)
    config = await invoke("settings", query="input/")
    config = await invoke(
        "bindings", name="hit", keys=["A"], mouse=[2], gamepad=[0], expected_sha256=config["sha256"], confirm=True
    )
    await invoke(
        "settings",
        action="set",
        key="display/window/size/viewport_width",
        value=700,
        expected_sha256=config["sha256"],
        confirm=True,
    )
    await invoke("graphics")
    await invoke("capture", view="editor")
    await invoke("capture", view="3d")
    await invoke("workspace", screen="2D")
    await asyncio.sleep(0.8)
    await invoke("capture", view="2d")
    await invoke("snapshot", action="record")
    await invoke(
        "edit",
        changes=[
            {"op": "add", "name": "Invalid", "type": "Label"},
            {"op": "set", "path": "Invalid", "properties": {"missing": 42}},
        ],
        fail="INVALID_VALUE",
    )
    assert (await invoke("tree"))["total"] == 2
    await invoke("edit", changes=[{"op": "set", "path": "Welcome", "properties": {"text": "Draft"}}], dry_run=True)
    assert (await invoke("snapshot", action="diff"))["total"] == 0
    await invoke(
        "edit",
        changes=[
            {"op": "add", "type": "StaticBody2D", "name": "Ground"},
            {
                "op": "add",
                "path": "Ground",
                "type": "CollisionShape2D",
                "name": "Bounds",
                "properties": {"shape": {"new": "RectangleShape2D", "properties": {"size": [300, 16]}}},
            },
            {"op": "copy", "path": "Ground", "name": "Twin"},
            {"op": "rename", "path": "Twin", "name": "Right"},
            {"op": "move", "path": "Right", "parent": "Ground"},
            {"op": "remove", "path": "Ground/Right"},
        ],
        dry_run=True,
    )
    await invoke(
        "edit",
        changes=[
            {"op": "add", "type": "Button", "name": "Go", "properties": {"text": "Start", "position": [60, 50]}},
            {"op": "group", "path": "Go", "name": "hud"},
            {"op": "add", "type": "AnimationPlayer", "name": "Anim"},
            {
                "op": "animation",
                "path": "Anim",
                "name": "jump",
                "duration": 1,
                "tracks": [{"path": "Go", "property": "position", "keys": [[0, [60, 50]], [1, [60, 90]]]}],
            },
        ],
        scene_id=state["scene_id"],
        version=state["version"],
    )
    assert (await invoke("snapshot", action="diff"))["total"] >= 2
    await invoke("edit", changes=[{"op": "remove", "path": "Go"}], version=-1, fail="STALE_VERSION")
    await invoke("scene", action="save", fail="CONFIRM_REQUIRED")
    await invoke("play", action="current", fail="DIRTY_EDITOR")
    await invoke("select", paths=["Go"])
    assert (await invoke("clip", path="Anim", name="jump", track=0))["total"] == 2
    await invoke("layout", path="Go")
    await invoke("history", action="undo")
    assert (await invoke("tree"))["total"] == 2
    await invoke("history", action="redo")
    assert (await invoke("tree"))["total"] == 4
    await invoke("scene", action="save", confirm=True)
    await invoke("scene", action="create", path="res://world.tscn")
    await asyncio.sleep(0.8)
    assert (await invoke("status"))["root"] == "World"
    await invoke(
        "asset", action="create", path="res://gold.tres", properties={"albedo_color": "#edc445", "metallic": 0.85}
    )
    await invoke(
        "edit",
        changes=[
            {
                "op": "add",
                "type": "MeshInstance3D",
                "name": "Mirror",
                "properties": {"mesh": {"new": "BoxMesh", "properties": {"material": {"resource": "res://gold.tres"}}}},
            },
            {"op": "add", "type": "Camera3D", "name": "Eye", "properties": {"position": [0, 0, 4]}},
            {"op": "add", "type": "DirectionalLight3D", "name": "Sun"},
            {"op": "add", "type": "CageWaterSurface3D", "name": "Sea", "properties": {"position": [0, -1, 0]}},
        ],
    )
    await invoke("edit", changes=[{"op": "mirror", "path": "Mirror", "enabled": True}, {"op": "trace", "mode": "auto"}])
    await invoke("inspect", path="Mirror", resource_chain=["mesh", "material"], query="metallic")
    await invoke("scene", action="save", confirm=True)
    await invoke("dependencies", path="res://world.tscn")
    await invoke(
        "edit",
        changes=[
            {"op": "resource", "path": "Mirror", "chain": ["mesh", "material"], "properties": {"metallic": 0.123}}
        ],
    )
    assert (await invoke("inspect", path="Mirror", resource_chain=["mesh", "material"], query="metallic"))[
        "properties"
    ][0]["value"] < 0.13
    assert (await invoke("asset", action="inspect", path="res://gold.tres", query="metallic"))["properties"][0][
        "value"
    ] > 0.8
    await invoke("history", action="undo")
    await invoke("scene", action="save", confirm=True)
    await invoke("preview", path="Mirror")
    await invoke("workspace", screen="3D")
    await asyncio.sleep(0.8)
    await invoke("capture", view="3d")
    await invoke("layout", path="Mirror")
    await invoke("logs", errors_only=True)
    draft = project / "draft.gd"
    draft.write_text("extends Node\n# independent\n", encoding="utf-8")
    await invoke("source", action="open", path="res://draft.gd")
    await asyncio.sleep(0.5)
    (project / ".test_unsaved").touch()
    await asyncio.sleep(0.9)
    tabs = await invoke("source", action="tabs")
    assert "#UNSAVED_DRAFT" in tabs["buffer"]["text"], tabs
    untouched = (project / "world.tscn").read_bytes()
    await invoke("scene", action="save", confirm=True, fail="UNSAVED_SCRIPTS")
    await invoke("scene", action="save", path="res://alternate.tscn", confirm=True, fail="UNSAVED_SCRIPTS")
    assert (project / "world.tscn").read_bytes() == untouched
    assert not (project / "alternate.tscn").exists() and draft.read_text() == "extends Node\n# independent\n"
    assert "#UNSAVED_DRAFT" in (await invoke("source", action="tabs"))["buffer"]["text"]
    (project / ".test_discard").touch()
    await asyncio.sleep(0.6)
    await invoke("play", action="current")
    await asyncio.sleep(4)
    game = await invoke("runtime")
    assert game["scene"] == "res://world.tscn"
    await invoke("tree", target="game")
    assert "pixel" in (await invoke("layout", path="Mirror", target="game"))
    await invoke("graphics", target="game")
    await invoke("input", kind="key", name="A")
    await invoke("capture", view="game")
    await invoke("runtime", action="pause")
    assert (await invoke("runtime", action="resume"))["paused"] is False
    await invoke("performance")
    await invoke("logs", target="game", errors_only=True)
    await invoke("play", action="stop")
    await asyncio.sleep(0.8)

    await invoke("scene", action="open", path="res://lab.tscn")
    await asyncio.sleep(0.8)
    named = "res://xp.gd"
    xp = await invoke(
        "source", action="write", path=named, text="class_name AwardXP\nextends Node\nvar rank: int = 3\n"
    )
    await invoke("files", action="rescan")
    await asyncio.sleep(1.0)
    invalid = await invoke(
        "source", action="validate", path=named, text="class_name AwardXP\nextends Node\nvar rank: int = 'bad'\n"
    )
    assert not invalid["valid"]
    xp = await invoke(
        "source", action="replace", path=named, match_text="= 3", text="= 4", expected_sha256=xp["sha256"]
    )
    assert xp["valid"] and "rank: int = 4" in (await invoke("source", action="read", path=named))["text"]
    title = "res://lab.gd"
    assert (
        await invoke(
            "source",
            action="validate",
            path="res://lab.cager",
            text="extends Node2D\nfn hello():\n\tlet hp = 8\n\treturn hp",
        )
    )["valid"]
    wrong = await invoke("source", action="validate", path=title, text="extends Node2D\nfunc broken(:\n\tpass")
    assert not wrong["valid"]
    assert (await invoke("logs", errors_only=True))["events"]
    game_code = (
        'extends Node2D\nvar hits: int = 0\nfunc _ready():\n\tprint("lab-ready")\n'
        'func _input(event):\n\tif event.is_action_pressed("hit"):\n\t\thit()\n'
        'func hit():\n\thits += 1\n\t$Welcome.text = "Hit"\n'
    )
    await invoke("source", action="write", path=title, text=game_code)
    await asyncio.sleep(0.6)
    assert (await invoke("files", action="search", query="lab-ready"))["total"] == 1
    disk = await invoke("source", action="read", path=title)
    await invoke("source", action="write", path=title, text=game_code, expected_sha256="wrong", fail="STALE_SOURCE")
    await invoke("source", action="write", path=title, text=game_code + "# validated\n", expected_sha256=disk["sha256"])
    await invoke(
        "edit",
        changes=[
            {"op": "script", "path": ".", "resource": title},
            {"op": "connect", "path": "Go", "signal": "pressed", "target": ".", "method": "hit"},
        ],
    )
    assert (await invoke("inspect", path="Go"))["signals"]["pressed"]
    await invoke("scene", action="save", confirm=True)
    await invoke("play", action="main")
    await asyncio.sleep(4)
    assert (await invoke("runtime"))["scene"] == "res://lab.tscn"
    assert "hit" in (await invoke("runtime"))["actions"]
    assert any(v["name"] == "hits" for v in (await invoke("watch"))["variables"])
    await invoke("watch", action="start", properties=["hits"], interval_ms=50, count=45)
    x, y = (await invoke("layout", path="Go", target="game"))["center"]
    await invoke("input", kind="motion", x=x, y=y)
    await invoke("input", kind="click", x=x, y=y)
    await asyncio.sleep(0.5)
    assert any(
        p["value"] == "Hit"
        for p in (await invoke("inspect", path="Welcome", target="game", query="text"))["properties"]
    )
    await invoke("input", kind="action", name="hit")
    await asyncio.sleep(0.5)
    welcome = await invoke("inspect", path="Welcome", target="game", query="text")
    assert any(p["value"] == "Hit" for p in welcome["properties"]), welcome
    series = await invoke("watch", action="read")
    assert series["samples"][0]["values"]["hits"] == 0
    assert series["samples"][-1]["values"]["hits"] >= 2
    await invoke("watch", action="clear")
    await invoke("logs", target="game")
    await invoke("play", action="stop")
    await asyncio.sleep(0.8)
    await invoke("source", action="open", path=title, line=2)
    await asyncio.sleep(0.8)
    assert (await invoke("source", action="tabs"))["current"] == title
    disk = await invoke("source", action="read", path=title)
    await invoke(
        "source", action="write", path=title, text=game_code, expected_sha256=disk["sha256"], fail="OPEN_SCRIPT"
    )
    assert (await invoke("source", action="breakpoint", path=title, line=3, enabled=True))["enabled"]
    assert not (await invoke("source", action="breakpoint", path=title, line=3, enabled=False))["enabled"]
    await invoke("source", action="close_clean", path=title, expected_sha256=disk["sha256"])
    await asyncio.sleep(0.8)
    await invoke(
        "source",
        action="replace",
        path=title,
        match_text="lab-ready",
        text="ready-fixed",
        expected_sha256=disk["sha256"],
    )
    await asyncio.sleep(0.8)
    await invoke("play", action="custom", path="res://lab.tscn")
    await asyncio.sleep(4)
    assert any("ready-fixed" in e["message"] for e in (await invoke("logs", target="game"))["events"])
    await invoke("play", action="stop")


async def main():
    with tempfile.TemporaryDirectory() as temp:
        sandbox = Path(temp)
        project = sandbox / "demo"
        shutil.copytree(HERE / "tests" / "fixture", project)
        subprocess.run([sys.executable, HERE / "install.py", "--project", project], check=True)
        # Exercise the actual editor plugin activation hook; don't install the runtime probe by hand.
        starter = project / "addons" / "enable_fixture"
        starter.mkdir()
        (starter / "plugin.cfg").write_text(
            '[plugin]\nname="Test bootstrap"\nauthor="Test"\nversion="1"\ndescription="Test only"\nscript="start.gd"\n'
        )
        (starter / "start.gd").write_text(
            '@tool\nextends EditorPlugin\nvar drafted=false\nfunc _enter_tree():\n\tcall_deferred("enable")\nfunc enable():\n\tEditorInterface.set_plugin_enabled("freecager_mcp",true)\nfunc _process(_delta):\n\tvar script_editor = EditorInterface.get_script_editor()\n\tif not drafted and FileAccess.file_exists("res://.test_unsaved"):\n\t\tdrafted=true\n\t\tvar editor=script_editor.get_current_editor().get_base_editor()\n\t\teditor.set_caret_line(1)\n\t\teditor.insert_text_at_caret("#UNSAVED_DRAFT ")\n\tif drafted and FileAccess.file_exists("res://.test_discard"):\n\t\tscript_editor.close_file("res://draft.gd")\n\t\tset_process(false)\n'
        )
        with (project / "project.godot").open("a") as f:
            f.write('\n[editor_plugins]\nenabled=PackedStringArray("res://addons/enable_fixture/plugin.cfg")\n')
        env = dict(
            os.environ,
            HOME=temp,
            XDG_CONFIG_HOME=temp + "/config",
            XDG_CACHE_HOME=temp + "/cache",
            XDG_DATA_HOME=temp + "/data",
            FREECAGER_MCP_PERMISSIONS="" if opts.read_only else "edit,play,code",
        )
        params = StdioServerParameters(
            command=sys.executable, args=[str(HERE / "server.py"), "--project", str(project)]
        )
        with (out / "editor.log").open("w") as log:
            editor = subprocess.Popen(
                [
                    opts.editor.resolve(),
                    "--editor",
                    "--path",
                    project,
                    "--audio-driver",
                    "Dummy",
                    "--rendering-method",
                    "gl_compatibility",
                    "--single-window",
                    "res://lab.tscn",
                ],
                env=env,
                stdout=log,
                stderr=subprocess.STDOUT,
            )
            try:
                for _ in range(250):
                    if (project / ".godot/freecager_mcp/editor/session").exists():
                        break
                    if editor.poll() is not None:
                        raise RuntimeError("Editor stopped early. Check editor.log")
                    await asyncio.sleep(0.10)
                else:
                    raise RuntimeError("Plugin did not register; check editor.log")
                await asyncio.sleep(2)
                probe = subprocess.run(
                    [sys.executable, HERE / "server.py", "--project", project, "--check"],
                    capture_output=True,
                    check=True,
                )
                assert json.loads(probe.stdout)["root"] == "Lab"
                async with stdio_client(params) as (read, write):
                    async with ClientSession(read, write) as session:
                        try:
                            await exercise(session, project)
                        finally:
                            await session.call_tool("play", {"action": "stop"})
                            await asyncio.sleep(0.8)
                print("PASS")
            finally:
                editor.terminate()
                editor.wait(timeout=12)


if __name__ == "__main__":
    asyncio.run(main())
