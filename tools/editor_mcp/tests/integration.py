"""Launch a disposable fixture using the real editor, then drive it over stdio MCP."""

from __future__ import annotations

import argparse
import asyncio
import base64
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

from mcp import ClientSession, StdioServerParameters, stdio_client

HERE = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("editor", type=Path)
parser.add_argument("--output", type=Path, default=Path("evidence"))
parser.add_argument("--read-only", action="store_true", help="Verify default permissions; no mutation or play grants")
parser.add_argument(
    "--guards-only", action="store_true", help="Run just the scene transaction and reference regressions"
)
parser.add_argument("--probe-only", action="store_true", help="Verify post-scan UID autoload lifecycle")
opts = parser.parse_args()
out = opts.output.resolve()
out.mkdir(parents=True, exist_ok=True)


def png_sample(path, x, y):
    """Sample an 8-bit RGB(A) viewport PNG without any image dependencies."""
    data = path.read_bytes()
    width, height, bits, color, compress, filt, interlace = struct.unpack(">IIBBBBB", data[16:29])
    assert bits == 8 and color in (2, 6) and not (compress or filt or interlace)
    assert 0 <= x < width and 0 <= y < height, (x, y, width, height)
    chunks = []
    pos = 8
    while pos < len(data):
        size, tag = struct.unpack_from(">I4s", data, pos)
        if tag == b"IDAT":
            chunks.append(data[pos + 8 : pos + 8 + size])
        pos += size + 12
    raw = zlib.decompress(b"".join(chunks))
    channels = {2: 3, 6: 4}[color]
    line_width = width * channels
    prev = bytearray(line_width)
    for scan in range(y + 1):
        start = scan * (line_width + 1)
        mode = raw[start]
        row = bytearray(raw[start + 1 : start + 1 + line_width])
        for i in range(line_width):
            a, c = (row[i - channels], prev[i - channels]) if i >= channels else (0, 0)
            b = prev[i]
            if mode == 1:
                row[i] = (row[i] + a) & 255
            elif mode == 2:
                row[i] = (row[i] + b) & 255
            elif mode == 3:
                row[i] = (row[i] + (a + b) // 2) & 255
            elif mode == 4:
                p = a + b - c
                row[i] = (row[i] + min((a, b, c), key=lambda q: abs(p - q))) & 255
            else:
                assert mode == 0
        prev = row
    return tuple(prev[x * channels : x * channels + 3])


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

    await probe_lifecycle(invoke, project)
    if opts.probe_only:
        if not opts.read_only:
            await audit_pack(invoke, project)
        return
    if opts.guards_only:
        await guard_scenarios(invoke, project)
        return
    state = await invoke("status")
    assert state["root"] == "Lab" and state["rt"]["cage"] is not None, state
    if opts.read_only:
        assert not any(state["permissions"].values())
        await invoke("tree")
        await invoke("edit", changes=[{"op": "remove", "path": "Welcome"}], fail="PERMISSION_REQUIRED")
        await invoke("play", action="main", fail="PERMISSION_REQUIRED")
        await invoke("source", action="write", path="res://lab.gd", text="extends Node", fail="PERMISSION_REQUIRED")
        await invoke("workspace", screen="3D", fail="PERMISSION_REQUIRED")
        await invoke("debugger", fail="PERMISSION_REQUIRED")
        await invoke(
            "export_data", action="pack", preset="Fixture Linux Data", confirm=True, fail="PERMISSION_REQUIRED"
        )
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
    # Reordering should be detectable and reversible, and node paths in clips protected.
    await invoke("snapshot", action="record", name="before-order")
    await invoke("edit", changes=[{"op": "move", "path": "Go", "parent": ".", "index": 0}])
    diff = await invoke("snapshot", action="diff", name="before-order")
    assert any(d.get("property") == "children_order" for d in diff["diff"])
    await invoke("history", action="undo")
    await invoke("edit", changes=[{"op": "rename", "path": "Go", "name": "Start"}], fail="BOUND_ANIMATION_PATH")
    await invoke("edit", changes=[{"op": "copy", "path": "Anim", "name": "Copied"}])
    await invoke(
        "edit",
        changes=[
            {
                "op": "animation_key",
                "path": "Copied",
                "name": "jump",
                "track": 0,
                "key_index": 1,
                "key_action": "update",
                "time": 0.75,
                "key_value": [75, 84],
            }
        ],
    )

    async def key(path):
        return (await invoke("clip", path=path, name="jump", track=0))["items"][1]["value"]

    assert await key("Copied") == [75, 84] and await key("Anim") == [60, 90]
    await invoke("history", action="undo")
    assert await key("Copied") == [60, 90] and await key("Anim") == [60, 90]
    await invoke("history", action="redo")
    assert await key("Copied") == [75, 84] and await key("Anim") == [60, 90]
    await invoke(
        "edit",
        changes=[
            {"op": "add", "name": "Floor", "type": "StaticBody2D"},
            {"op": "add", "path": "Floor", "name": "Missing", "type": "CollisionShape2D"},
            {
                "op": "add",
                "name": "Marker",
                "type": "ColorRect",
                "properties": {"position": [260, 180], "size": [64, 40], "color": "#f4b827"},
            },
        ],
    )
    await invoke("workspace", screen="2D")
    await asyncio.sleep(0.8)
    warning = await invoke("inspect", path="Floor/Missing")
    assert (
        warning["warning_source"] == "scene_dock" and warning["warnings"] and "shape" in warning["warnings"][0].lower()
    ), warning
    await invoke("zoom2d", factor=2)
    await invoke("focus", path="Marker")
    await asyncio.sleep(0.6)
    marker = await invoke("layout", path="Marker")
    assert abs(marker["transform"][0][0] - 2) < 0.01, marker
    assert (
        abs(marker["center"][0] - marker["size"][0] / 2) < 10 and abs(marker["center"][1] - marker["size"][1] / 2) < 10
    ), marker
    await invoke("capture", view="2d", width=1600)
    pixel = png_sample(out / "2d.png", *(round(x) for x in marker["center"]))
    assert all(abs(a - b) <= 3 for a, b in zip(pixel, (244, 184, 39))), (marker, pixel)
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
    refs = await invoke("files", action="references", paths=["res://gold.tres"])
    assert {"dependent": "res://world.tscn", "reference": "res://gold.tres"} in refs["items"], refs
    await invoke("files", action="reveal", paths=["res://gold.tres"])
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
    shared = await invoke("asset", action="inspect", path="res://gold.tres", query="metallic")
    await invoke(
        "asset",
        action="patch_shared",
        path="res://gold.tres",
        properties={"metallic": 0.72},
        fail="REVIEW_SHARED_ASSET",
    )
    edit_result = await invoke(
        "asset",
        action="patch_shared",
        path="res://gold.tres",
        properties={"metallic": 0.72},
        confirm=True,
        expected_sha256=shared["sha256"],
    )
    assert edit_result["refreshed"] and edit_result["sha256"] != shared["sha256"]
    assert (
        abs(
            (await invoke("inspect", path="Mirror", resource_chain=["mesh", "material"], query="metallic"))[
                "properties"
            ][0]["value"]
            - 0.72
        )
        < 0.001
    )
    await invoke("preview", path="Mirror")
    await invoke("workspace", screen="3D")
    await asyncio.sleep(0.8)
    await invoke("capture", view="3d")
    await invoke("layout", path="Mirror")
    await invoke("focus", path="Mirror")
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
        'extends Node2D\n@export var level: PackedScene\n@export var score_label: Label\n@export var rewards: Array[int] = [1]\nvar hits: int = 0\nfunc _ready():\n\tvar base_score := 10\n\tprint("lab-ready")\n\thits = base_score - 10\n'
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
    await invoke("edit", changes=[{"op": "set", "properties": {"score_label": {"node": "Go"}}}], fail="INVALID_VALUE")
    await invoke("edit", changes=[{"op": "set", "properties": {"rewards": [2, "not an int"]}}], fail="INVALID_VALUE")
    await invoke(
        "edit", changes=[{"op": "set", "properties": {"score_label": {"node": "../Other"}}}], fail="INVALID_VALUE"
    )
    await invoke(
        "edit",
        changes=[
            {
                "op": "set",
                "properties": {
                    "level": {"resource": "res://world.tscn"},
                    "score_label": {"node": "Welcome"},
                    "rewards": [2, 7, 9],
                },
            }
        ],
    )
    assert (await invoke("inspect", path=".", query="score_label"))["properties"][0]["value"]["node"] == "Welcome"
    assert (await invoke("inspect", path=".", query="rewards"))["properties"][0]["value"] == [2, 7, 9]
    await invoke("history", action="undo")
    assert (await invoke("inspect", path=".", query="rewards"))["properties"][0]["value"] == [1]
    await invoke("history", action="redo")
    await invoke("scene", action="save", confirm=True)
    await invoke("play", action="main")
    await asyncio.sleep(4)
    assert (await invoke("runtime"))["scene"] == "res://lab.tscn"
    exported = await invoke("inspect", path=".", target="game", query="score_label")
    assert exported["properties"][0]["value"]["node"] == "Welcome", exported
    assert (
        next(
            p
            for p in (await invoke("inspect", path=".", target="game", query="level"))["properties"]
            if p["name"] == "level"
        )["value"]["resource"]
        == "res://world.tscn"
    )
    assert (await invoke("inspect", path=".", target="game", query="rewards"))["properties"][0]["value"] == [2, 7, 9]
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
    assert (await invoke("source", action="breakpoint", path=title, line=8, enabled=True))["enabled"]
    await invoke("play", action="main")
    for _ in range(20):
        await asyncio.sleep(0.2)
        pause = await invoke("debugger")
        if pause["paused"] and pause.get("frames"):
            break
    assert pause["paused"] and pause["frames"][0]["path"] == title, pause
    await invoke("debugger", action="frame", frame=0)
    await asyncio.sleep(0.35)
    local = await invoke("debugger", action="locals")
    assert any(v["name"] == "Locals/base_score" and v["value"] == 10 for v in local["variables"]), local
    await invoke("debugger", action="over")
    for _ in range(20):
        await asyncio.sleep(0.2)
        after = await invoke("debugger")
        if after.get("frames") and after["frames"][0]["line"] != pause["frames"][0]["line"]:
            break
    assert after["paused"] and after["frames"][0]["line"] != pause["frames"][0]["line"], after
    await invoke("debugger", action="resume")
    await asyncio.sleep(0.6)
    assert not (await invoke("debugger"))["paused"]
    await invoke("play", action="stop")
    await asyncio.sleep(0.6)
    assert not (await invoke("source", action="breakpoint", path=title, line=8, enabled=False))["enabled"]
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
    await asyncio.sleep(0.8)
    await audit_pack(invoke, project, "ready-fixed")
    await guard_scenarios(invoke, project)


async def audit_pack(invoke, project, expected_output=""):
    presets = await invoke("export_data")
    assert any(preset["name"] == "Fixture Linux Data" for preset in presets["presets"]), presets
    await invoke("export_data", action="pack", preset="Fixture Linux Data", fail="CONFIRM_LOCAL_EXPORT")
    project_config_before_pack = (project / "project.godot").read_bytes()
    pack = await invoke("export_data", action="pack", preset="Fixture Linux Data", confirm=True)
    assert (project / "project.godot").read_bytes() == project_config_before_pack
    assert (await invoke("status"))["probe"]["stored_as"] == "uid"
    artifact = project / pack["file"].removeprefix("res://")
    assert artifact.read_bytes().startswith(b"GDPC") and artifact.stat().st_size == pack["bytes"]
    standalone = project.parent / "standalone"
    standalone.mkdir()
    run = subprocess.run(
        [
            opts.editor.resolve(),
            "--headless",
            "--path",
            standalone,
            "--main-pack",
            artifact,
            "--audio-driver",
            "Dummy",
            "--quit-after",
            "30",
        ],
        cwd=standalone,
        capture_output=True,
        text=True,
        timeout=30,
        check=True,
        env={
            **os.environ,
            "FREECAGER_TEST_PACK_AUDIT": "1",
            "HOME": str(project.parent),
            "XDG_CONFIG_HOME": str(project.parent / "pack-config"),
            "XDG_DATA_HOME": str(project.parent / "pack-data"),
            "XDG_CACHE_HOME": str(project.parent / "pack-cache"),
        },
    )
    (out / "pck-run.log").write_text(run.stdout + "\n" + run.stderr)
    assert expected_output in run.stdout and "SCRIPT ERROR:" not in run.stderr, run
    audit = json.loads(
        next(line.removeprefix("PACK_AUDIT ") for line in run.stdout.splitlines() if line.startswith("PACK_AUDIT "))
    )
    assert audit.pop("companion") and not any(audit.values()), audit
    assert not (standalone / ".godot/freecager_mcp/game/session").exists()
    await invoke("export_data", action="pack", preset="Fixture Linux Data", confirm=True, fail="OUTPUT_EXISTS")


async def probe_lifecycle(invoke, project):
    config = project / "project.godot"
    companion = "*res://companion.gd"

    def read_autoload(key):
        for line in config.read_text().splitlines():
            if line.startswith(key + "="):
                return json.loads(line.split("=", 1)[1])
        return None

    async def command(action):
        done = project / ".test_probe_result"
        done.unlink(missing_ok=True)
        writing = project / ".probe-tmp"
        writing.write_text(action)
        writing.replace(project / ".test_probe_request")
        for _ in range(120):
            await asyncio.sleep(0.05)
            if done.exists():
                try:
                    result = json.loads(done.read_text())
                except json.JSONDecodeError:
                    continue
                assert result["action"] == action and result["companion"] == companion, result
                for _ in range(100):
                    if read_autoload("FreeCagerDebugProbe") == result["value"]:
                        break
                    await asyncio.sleep(0.05)
                assert read_autoload("FreeCagerDebugProbe") == result["value"], (action, config.read_text())
                assert read_autoload("Companion") == companion
                return result["value"]
        raise AssertionError("Native plugin toggle did not complete: " + action)

    original = read_autoload("FreeCagerDebugProbe")
    assert original and original.startswith("*uid://"), config.read_text()
    assert read_autoload("Companion") == companion
    print("Native post-scan autoload entry:", original, flush=True)
    assert (await invoke("status"))["probe"]["stored_as"] == "uid"
    if opts.read_only:
        return

    async def play():
        await invoke("play", action="main")
        await asyncio.sleep(4)
        assert (await invoke("runtime"))["scene"] == "res://lab.tscn"
        await invoke("play", action="stop")
        await asyncio.sleep(0.6)

    await play()
    assert await command("disable") is None
    await invoke("status", fail="OFFLINE")
    assert await command("enable") == original
    assert (await invoke("status"))["probe"]["state"] == "ready"
    await play()

    assert await command("disable") is None
    collision = await command("foreign")
    assert collision and collision.startswith("*uid://") and collision != original
    assert await command("enable") == collision
    await invoke("play", action="main", fail="PROBE_NAME_CONFLICT")
    assert await command("disable") == collision
    assert await command("clear_fixture") is None

    broken = await command("missing_uid")
    assert await command("enable") == broken
    assert (await invoke("status"))["probe"]["state"] == "unresolved_uid"
    await invoke("play", action="main", fail="PROBE_UID_UNRESOLVED")
    assert await command("disable") == broken
    assert await command("clear_fixture") is None

    legacy = await command("legacy")
    assert legacy == "*res://addons/freecager_mcp/probe.gd"
    assert await command("enable") == legacy
    assert (await invoke("status"))["probe"]["stored_as"] == "path"
    assert await command("disable") is None
    assert await command("enable") == original


async def guard_scenarios(invoke, project):
    await invoke("scene", action="open", path="res://guard.tscn")
    await asyncio.sleep(0.8)
    await invoke(
        "edit", changes=[{"op": "set", "properties": {"berths": [{"node": "Harbor/East"}, {"node": "Harbor/West"}]}}]
    )
    await invoke("scene", action="save", confirm=True)
    await invoke("select", paths=["Tabs/Freight"])
    await invoke("snapshot", action="record", name="safe-baseline")
    state = await invoke("status")
    guard_disk = (project / "guard.tscn").read_bytes()
    assert state["root"] == "Guard" and not state["unsaved"] and state["selected"] == ["Tabs/Freight"], state
    original = {
        "tab": (await invoke("inspect", path="Tabs"))["current_tab"],
        "tabs": [(await invoke("layout", path="Tabs/" + p))["visible"] for p in ("Sailings", "Freight")],
        "dropdown": (await invoke("inspect", path="Dropdown"))["items"],
        "manifest": (await invoke("inspect", path="Manifest"))["items"],
    }
    assert (
        original["tab"] == 1
        and original["tabs"] == [False, True]
        and original["dropdown"] == ["North", "South", "East"]
    ), original

    async def intact():
        verify = await invoke("status")
        assert all(verify[k] == state[k] for k in ("scene_id", "version", "selected", "unsaved")), verify
        assert (await invoke("snapshot", action="diff", name="safe-baseline"))["total"] == 0
        assert (await invoke("inspect", path="Tabs"))["current_tab"] == original["tab"]
        for p, value in zip(("Sailings", "Freight"), original["tabs"]):
            assert (await invoke("layout", path="Tabs/" + p))["visible"] == value
        assert (await invoke("inspect", path="Dropdown"))["items"] == original["dropdown"]
        assert (await invoke("inspect", path="Manifest"))["items"] == original["manifest"]
        assert (project / "guard.tscn").read_bytes() == guard_disk

    tab_remove = {"op": "remove", "path": "Tabs/Sailings"}
    sibling = {"op": "set", "path": "Harbor/East", "properties": {"position": [12, 30]}}
    for changes, code in [
        ([tab_remove], "STATEFUL_CONTAINER"),
        ([sibling, tab_remove], "STATEFUL_CONTAINER"),
        ([{"op": "set", "path": "Dropdown", "properties": {"item_count": 1}}], "COMPOUND_SETTER"),
        ([sibling, {"op": "set", "path": "Manifest", "properties": {"item_count": 1}}], "COMPOUND_SETTER"),
        ([{"op": "remove", "path": "Harbor/West"}], "BOUND_NODE_REFERENCE"),
        ([{"op": "rename", "path": "Harbor/Beacon", "name": "Signal"}], "BOUND_NODE_PATH"),
        ([{"op": "move", "path": "Harbor/East", "parent": "."}], "BOUND_NODE_PATH"),
        ([sibling, {"op": "set", "path": "Dropdown", "properties": {"unknown_field": 1}}], "INVALID_VALUE"),
    ]:
        for dry in (True, False):
            refusal = await invoke("edit", changes=changes, dry_run=dry, fail=code)
            assert refusal["live_unchanged"] and refusal["phase"] == "preflight", refusal
        await asyncio.sleep(0.1)
        await intact()
    draft = await invoke(
        "edit", changes=[{"op": "remove", "path": "West", "name": "unused"}], dry_run=True, fail="NODE_NOT_FOUND"
    )
    assert draft["live_unchanged"]
    rehearsal = await invoke("edit", changes=[sibling], dry_run=True)
    assert rehearsal["dry_run"] and "id" not in rehearsal["operations"][0]
    await intact()
    # An object reference can safely follow a rename; the native serializer
    # writes its new relative path. The transform and object links survive undo.
    await invoke("edit", changes=[{"op": "rename", "path": "Harbor/West", "name": "WestBerth"}])
    await invoke("scene", action="save", confirm=True)
    assert 'NodePath("Harbor/WestBerth")' in (project / "guard.tscn").read_text()
    await invoke("history", action="undo")
    assert (await invoke("snapshot", action="diff", name="safe-baseline"))["total"] == 0
    await invoke("scene", action="save", confirm=True)
    assert 'NodePath("Harbor/West")' in (project / "guard.tscn").read_text()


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
        shutil.copyfile(HERE / "tests" / "enable_fixture.gd", starter / "start.gd")
        with (project / "project.godot").open("a") as f:
            f.write(
                '\n[editor_plugins]\nenabled=PackedStringArray("res://addons/enable_fixture/plugin.cfg")\n'
                '\n[autoload]\nCompanion="*res://companion.gd"\n'
            )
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
