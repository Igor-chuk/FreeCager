"""Exercise the actual CAGE editor and its stdio server on an isolated X11 desktop.

The optional --isolated-x11 test uses XTest mouse and keyboard events. Do not
run it against a shared/user desktop. Needs xwininfo, libXtst, default scale
and at least 1364x992. Otherwise start with a typed creation instead.
"""

from __future__ import annotations

import argparse
import asyncio
import base64
import ctypes as ct
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

from mcp import ClientSession, StdioServerParameters, stdio_client

HERE = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("editor", type=Path)
parser.add_argument("--output", type=Path, required=True)
parser.add_argument("--isolated-x11", action="store_true")
parser.add_argument(
    "--compact-x11",
    action="store_true",
    help="Test keyboard/mouse render actions at 1280x720 on an isolated X11 desktop",
)
parser.add_argument("--fillet-x11", action="store_true", help="Isolated 1280x720 XTest: chain and preview fillets")
parser.add_argument("--recipe", type=Path)
parser.add_argument("--linked-drafts", action="store_true", help="Exercise reference-based modifier snapshots")
parser.add_argument(
    "--studio-regressions", type=Path,
    help="Run an isolated copy of the Studio example with snapshots produced by verify.gd -- --save-examples",
)
opts = parser.parse_args()
out = opts.output.resolve()
out.mkdir(parents=True, exist_ok=True)
label = opts.recipe.stem.capitalize() if opts.recipe else "Example"
calls = 0


class Desktop:
    def __init__(self, width=1364, height=992):
        x = self.x = ct.CDLL("libX11.so.6")
        self.xt = ct.CDLL("libXtst.so.6")
        x.XOpenDisplay.restype = ct.c_void_p
        self.d = d = ct.c_void_p(x.XOpenDisplay(None))
        assert d.value
        tree = subprocess.check_output(["xwininfo", "-root", "-tree"], text=True)
        assert "1 child:" in tree and "Forge Lab" in tree, tree
        handle = int(next(line for line in tree.splitlines() if "Forge Lab" in line).split()[0], 16)
        x.XMoveResizeWindow(d, handle, 0, 0, width, height)
        x.XSetInputFocus(d, handle, 2, 0)
        x.XSync(d, 0)
        time.sleep(0.65)

    def inputs(self, *actions):
        x, xt, d = self.x, self.xt, self.d
        for action in actions:
            if isinstance(action, tuple):
                xt.XTestFakeMotionEvent(d, -1, *action, 0)
                for down in (1, 0):
                    xt.XTestFakeButtonEvent(d, 1, down, 0)
            else:
                codes = [x.XKeysymToKeycode(d, x.XStringToKeysym(key.encode())) for key in action.split("+")]
                assert all(codes)
                for code in codes:
                    xt.XTestFakeKeyEvent(d, code, 1, 0)
                for code in reversed(codes):
                    xt.XTestFakeKeyEvent(d, code, 0, 0)
            x.XSync(d, 0)
            time.sleep(0.40)
        time.sleep(0.35)

    def hover(self, x, y):
        self.xt.XTestFakeMotionEvent(self.d, -1, x, y, 0)
        self.x.XSync(self.d, 0)
        time.sleep(0.85)


def stamp(state, mesh=False):
    keys = ["model", "scene_id", "version"]
    if mesh:
        keys.append("source_id")
    return {key: state[key] for key in keys}


async def studio_regressions(invoke, project):
    async def open_scene(name):
        path = f"res://{name}.tscn"
        await invoke("scene", action="open", path=path, confirm=True)
        for _ in range(120):
            state = await invoke("status")
            if state.get("scene") == path:
                await asyncio.sleep(.2)
                return
            await asyncio.sleep(.1)
        raise AssertionError(f"Scene did not open: {path}")

    await open_scene("Linnet")
    hull = await invoke("forge_inspect", model="PaintedHull", part="Linnet")
    rails = hull["geometry"]["rails"]["sections"]
    assert len(rails) == 18
    assert hull["geometry"]["faces"][0]["finish"] == "LinnetLacquer"
    edit = dict(operations=[dict(op="shade", part="Linnet", angle=42, weighted=True)])
    await invoke("forge_edit", **hull["guard"], **edit)
    await invoke("forge_edit", **hull["guard"], **edit, dry_run=False, confirm=True)
    after = await invoke("forge_inspect", model="PaintedHull", part="Linnet")
    assert after["geometry"]["rails"]["sections"] == rails
    assert after["geometry"]["shading"]["weighted"]
    await invoke("history", action="undo")
    before = await invoke("forge_inspect", model="PaintedHull", part="Linnet")
    assert not before["geometry"]["shading"]["weighted"]
    await invoke("history", action="redo")
    after = await invoke("forge_inspect", model="PaintedHull", part="Linnet")
    assert after["geometry"]["shading"]["weighted"]
    await invoke("forge_take", **after["guard"], take="Wave", recipe={"keys":[{"bone":"Linnet","xyz":[0,5,0],"frame":0}]})
    await invoke("scene", action="save", confirm=True)
    raw = (project / "Linnet.tscn").read_text()
    assert "LinnetLacquer" in raw and "shader_parameter/base_tint" in raw
    assert "material_override =" not in raw
    await open_scene("Walker")
    readback = await invoke("forge_inspect", model="Source", take="Walker", at_frame=11)
    assert readback["motion"]["recipe"]["overlay"] == ""
    assert readback["motion"]["recipe"]["bones"][0]["parent"] == ""
    recipe = readback["motion"]["recipe"]
    args = dict(**readback["guard"], take="WalkerClone", recipe=recipe)
    await invoke("forge_take", **args)
    await invoke("forge_take", **args, dry_run=False, confirm=True)
    copy = await invoke("forge_inspect", model="Source", take="WalkerClone", at_frame=11)
    assert copy["motion"]["joints"] == readback["motion"]["joints"]
    await invoke("history", action="undo")
    state = await invoke("forge_inspect", model="Source")
    assert state["takes"] == [dict(name="Walker",visible=True)]
    await invoke("history", action="redo")
    state = await invoke("forge_inspect", model="Source")
    assert state["takes"] == [dict(name="Walker",visible=False),dict(name="WalkerClone",visible=True)]
    await invoke("scene", action="save", confirm=True)
    assert '[node name="WalkerClone"' in (project / "Walker.tscn").read_text()
    await open_scene("Linnet")
    reopened = await invoke("forge_inspect", model="PaintedHull", part="Linnet")
    assert reopened["geometry"]["shading"]["weighted"]
    assert reopened["geometry"]["faces"][0]["finish"] == "LinnetLacquer"
    await invoke("forge_edit", **reopened["guard"], **edit)
    report = await invoke("forge_export",**reopened["guard"],path="res://test_lacquer.glb",confirm=True)
    assert report["round_trip"]
    await open_scene("Walker")
    copy = await invoke("forge_inspect", model="Source", take="WalkerClone", at_frame=11)
    assert copy["motion"]["joints"] == readback["motion"]["joints"]
    assert all("pole" in g for g in copy["motion"]["recipe"]["ik"])
    recipe = dict(copy["motion"]["recipe"], keys=[], active="Idle", frames=96,
                  retarget={"take":"Walker","name":"Transferred"})
    args = dict(**copy["guard"],take="Adapted",recipe=recipe)
    await invoke("forge_take", **args)
    await invoke("forge_take", **args, dry_run=False, confirm=True)
    baked = await invoke("forge_inspect", model="Source", take="Adapted", at_frame=22)
    saved = baked["motion"]["recipe"]
    assert saved["active"] == "Transferred" and "retarget" not in saved
    assert len(saved["keys"])==len(copy["motion"]["recipe"]["keys"])
    for a,b in zip(baked["motion"]["joints"],copy["motion"]["joints"],strict=True):
        assert a["bone"]==b["bone"] and max(abs(x-y) for x,y in zip(a["position"],b["position"])) < 2e-5
    await invoke("history",action="undo")
    print("PASS real Walker → Adapted: twice the frame count, same pose, IK and Undo",flush=True)
    await open_scene("Kiln")
    readback = await invoke("forge_inspect", model="Source", take="Kiln", at_frame=85)
    response = readback["motion"]["response"]
    assert response["cut"] == "volume" and response["collision"] == "debris"
    assert response["fragment_contacts"] > 0 and response["generated"] == 31
    args = dict(**readback["guard"], take="KilnClone", recipe=readback["motion"]["recipe"])
    await invoke("forge_take", **args)
    await invoke("forge_take", **args, dry_run=False, confirm=True)
    copy = await invoke("forge_inspect", model="Source", take="KilnClone", at_frame=85)
    assert copy["motion"]["response"] == response
    await invoke("history", action="undo")
    print("PASS Kiln volumetric response and collision readback; clone and undo", flush=True)
    print("PASS Linnet shade/save/reopen/export; Walker inspect→clone/Undo/Redo/save/reopen",flush=True)


async def exercise(session, project, phase):
    await session.initialize()

    async def invoke(tool, *, fail=None, shot=None, **arguments):
        global calls
        calls += 1
        start = time.perf_counter()
        response = await session.call_tool(tool, arguments)
        data = json.loads(response.content[0].text)
        print(
            calls,
            tool,
            round(time.perf_counter() - start, 3),
            data.get("error", data.get("triangles", "ok")),
            flush=True,
        )
        assert data.get("error") == fail and bool(response.is_error) == bool(fail), (tool, arguments, data)
        if shot:
            (out / (shot + ".png")).write_bytes(base64.b64decode(response.content[1].data))
        return data

    capabilities = await invoke("forge_capabilities")
    assert len(capabilities["operations"]) >= 18
    spec = await invoke("forge_capabilities", operation="bevel")
    assert spec["operations"] == {"bevel": capabilities["operations"]["bevel"]}
    assert "width" in spec["operations"]["bevel"]["required"]
    await invoke("forge_capabilities", operation="missing", fail="FORGE_INVALID")
    state = await invoke("forge_inspect")
    assert state["scene_id"] and isinstance(state["version"], int), state
    if phase == "studio":
        arch = dict(model="Arch",scene_id=state["scene_id"],version=state["version"],create=True,
                    operations=[dict(op="box",part="Left",at=[-1,0,0]),dict(op="box",part="Right",at=[1,0,0]),
                                dict(op="bridge",part="Arch",first=dict(part="Left",face=1),second=dict(part="Right",face=0),
                                     rise=.32,drift=-.16,waist=.85,segments=8,weld=True)])
        await invoke("forge_edit",**arch)
        await invoke("forge_edit",**arch,dry_run=False,confirm=True)
        arc = await invoke("forge_inspect",model="Arch",part="Arch")
        assert arc["triangles"] > 24
        await invoke("history",action="undo")
        # Save only the dedicated, temporary lab after undo; do not bypass other dirty scene checks.
        await invoke("scene",action="save",confirm=True)
        await studio_regressions(invoke, project)
        return
    if phase == "readonly":
        assert (await invoke("status"))["permissions"]["edit"] is False
        for tool, extras in [
            ("forge_view", {}),
            ("forge_edit", {"operations": [{"op": "box", "part": "Bad"}], "dry_run": False, "confirm": True}),
            ("forge_export", {"path": "res://denied.glb", "confirm": True}),
        ]:
            await invoke(tool, **stamp(state), **extras, fail="PERMISSION_REQUIRED")
        await invoke("forge_take", model="Probe", take="Cut", recipe={}, scene_id=state["scene_id"],
                     version=state["version"], source_id="0", fail="PERMISSION_REQUIRED")
        await invoke("forge_render")
        await invoke("forge_render", settings={"mode": "Render"}, fail="PERMISSION_REQUIRED")
        assert not (project / "denied.glb").exists()
        return
    if phase == "reopen":
        panel = await invoke("forge_inspect", model="Lantern", part="Panel")
        assert panel["geometry"] == json.loads((out / "fillet.json").read_text())
        shell = await invoke("forge_inspect", model="Lantern", part="Housing")
        assert shell["geometry"]["rails"]["steps"] == 4 and len(shell["geometry"]["vertices"]) == 36
        export = await invoke("forge_export", **shell["guard"], path="res://reopened_lantern.glb", confirm=True)
        assert export["round_trip"] and export["triangles"] == panel["triangles"]
        state = await invoke("forge_inspect", part="Box1", model="Model1")
        assert state["polygons"] == 14 and state["geometry"]["faces"][4]["finish"] == "oxide", state
        changed = await invoke(
            "forge_edit",
            **stamp(state, True),
            operations=[{"op": "transform", "part": "Box1", "delta": [0, 0.2, 0]}],
            dry_run=False,
            confirm=True,
        )
        assert abs(changed["min"][1] + 0.3) < 1e-5
        await invoke("history", action="undo")
        await invoke(
            "forge_export", **stamp(await invoke("forge_inspect"), True), path="res://reopened.glb", confirm=True
        )
        if opts.recipe:
            if label == "Cinder":
                cowl = await invoke("forge_inspect", model=label, part="Cowl__Shell")
                rail = cowl["geometry"]["rails"]
                assert rail["strips"][-1] == "Topcoat" and len(rail["sections"]) == 6
                assert len(cowl["parts"]) >= 185 and cowl["triangles"] > 40000
                controls = await invoke("forge_inspect", model=label, part="Controls__Lever")
                assert controls["geometry"]["tube"]["sides"] == 12
                assert controls["materials"]["SeatSkin"]["type"] == "Hide"
                a = rail["sections"]
                a[1]["x"] += 0.021
                await invoke(
                    "forge_edit",
                    **stamp(cowl, True),
                    operations=[{"op": "rails", "part": "Cowl__Shell", "replace": True, "sections": a}],
                    dry_run=False,
                    confirm=True,
                )
                b = await invoke("forge_inspect", model=label, part="Cowl__Shell")
                assert b["geometry"]["rails"]["strips"] == rail["strips"]
                assert abs(a[1]["x"] - b["geometry"]["rails"]["sections"][1]["x"]) < 1e-8
                await invoke("history", action="undo")
                after = await invoke("forge_inspect", model=label, part="Cowl__Shell")
                assert after["geometry"]["vertices"] == cowl["geometry"]["vertices"]
            demo = await invoke("forge_inspect", model=label)
            await invoke("forge_export", **stamp(demo, True), path="res://second.glb", confirm=True)
            assert (project / "second.glb").stat().st_size > 10000
        return
    assert state["models"] == []
    await invoke("forge_capture", fail="NO_FRAME")
    # Exercise the installed contract on both sides of the actual transport.
    for name, operation in capabilities["operations"].items():
        dry = await invoke(
            "forge_edit",
            model="Probe",
            scene_id=state["scene_id"],
            version=state["version"],
            create=True,
            operations=operation["example_operations"],
        )
        assert dry["dry_run"] and dry["guard"]["version"] == state["version"], name
        assert "source_id" not in dry["guard"]
    assert (await invoke("forge_inspect", guard_only=True))["models"] == []
    preview = await invoke(
        "forge_edit",
        model="Probe",
        scene_id=state["scene_id"],
        version=state["version"],
        create=True,
        operations=capabilities["operations"]["bevel"]["example_operations"],
        preview="model",
        shot="00-draft",
    )
    assert preview["dry_run"] and preview["preview"] == "model" and preview["bevels"][0]["edges"] == 2
    assert (out / "00-draft.png").stat().st_size > 5000
    assert "_evaluation" not in preview and "_draft" not in preview
    assert preview["affected_parts"] and preview["expanded_budget"]["shells"][1] == 768
    assert preview["camera"]["evaluation_hits"] >= 2
    stack = [
        {"kind": "Array", "count": 3, "offset": [0.0, 0.6, 0.0]},
        {"kind": "Mirror", "axis": "x", "pivot": 0.1},
        {"kind": "Polar", "axis": "y", "origin": [0, 0, 0], "count": 4},
    ]
    linked = await invoke(
        "forge_edit", model="Probe", scene_id=state["scene_id"], version=state["version"], create=True,
        operations=[
            {"op": "box", "part": "Fin", "size": [.45,.33,.16], "at": [1.4,0,.4], "finish": "bronze"},
            {"op": "modifiers", "part": "Fin", "stack": stack},
        ],
        preview="model", shot="00-modifiers",
    )
    assert linked["affected_parts"] == ["Fin"] and linked["evaluated_shells"] == 24
    assert linked["camera"]["linked_shells"] == (24 if opts.linked_drafts else 0)
    assert linked["guard"] == preview["guard"] and linked["rt_material_limits"] == {}
    untouched = await invoke("forge_inspect")
    assert untouched["models"] == [] and untouched["guard"] == state["guard"]
    assert untouched["workspace_visible"] == state["workspace_visible"]
    desktop = None
    if opts.isolated_x11:
        desktop = Desktop()
        desktop.inputs((894, 20), (1057, 587), "2", (544, 485))
    else:
        await invoke(
            "forge_edit",
            **{**stamp(state), "model": "Model1"},
            operations=[{"op": "box", "part": "Box1"}],
            create=True,
            dry_run=False,
            confirm=True,
        )
        state = await invoke("forge_inspect")
        await invoke("forge_view", **stamp(state), part="Box1", face=4, view="Studio")
    await invoke("capture", view="editor", width=1500, shot="01-human")
    human = await invoke("forge_inspect", part="Box1")
    assert human["selection"]["face"] == 4 and human["polygons"] == 6, human
    assert human["geometry"]["faces"][4]["normal"] == [0, 0, 1]
    src = stamp(human, True)
    source = dict(src, take="Sway", recipe={"keys": [
        {"bone": "Box1", "frame": 0, "xyz": [0, 0, 0]},
        {"bone": "Box1", "frame": 12, "xyz": [0, 33, 5]},
    ]})
    assert (await invoke("forge_take", **source))["hidden"] == ["Model1"]
    await invoke("forge_take", **source, dry_run=False, fail="CONFIRM_REQUIRED")
    await invoke("forge_take", **dict(source, recipe={"keys": [
        {"bone": "Missing", "frame": 0, "xyz": [0, 0, 0]}]}), fail="FORGE_INVALID")
    await invoke("forge_take", **source, dry_run=False, confirm=True)
    await invoke("forge_take", **source, fail="STALE_VERSION")
    assert (await invoke("forge_inspect"))["takes"] == [{"name": "Sway", "visible": True}]
    pose = (await invoke("forge_inspect", model="Model1", take="Sway", at_frame=12))["motion"]
    assert abs(pose["joints"][0]["orientation_deg"][1] - 33.0) < .02, pose
    assert len(pose["recipe"]["keys"]) == 2
    await invoke("forge_inspect", take="Sway", at_frame=1000, fail="FORGE_INVALID")
    await invoke("history", action="undo")
    assert not (await invoke("forge_inspect"))["takes"]
    await invoke("history", action="redo")
    assert (await invoke("forge_inspect"))["takes"][0]["visible"]
    await invoke("history", action="undo")
    human = await invoke("forge_inspect", part="Box1")
    await invoke("forge_view", **stamp(human), part="Box1", face=4, view="Studio")
    src = stamp(human, True)
    foil = dict(src, take="Foil", recipe={
        "flows": [{"kind": "leaves", "count": 16}],
        "panel": {"part": "Box1", "material": "clay", "contact_fx": "dust",
                  "hits": [{"frame": 8, "u": .36, "v": .55, "force": 1.65}]}
    })
    await invoke("forge_take", **foil, dry_run=False, confirm=True)
    split = (await invoke("forge_inspect", take="Foil", at_frame=12))["motion"]
    assert 0 < split["response"]["detached"] < split["response"]["generated"], split
    assert split["recipe"]["flows"][0]["count"] == 16
    await invoke("history", action="undo")
    src = stamp(await invoke("forge_inspect", part="Box1"), True)
    ops = [
        {"op": "extrude", "part": "Box1", "face": 4, "distance": 0.2, "inset": 0.38},
        {"op": "finish", "part": "Box1", "face": 4, "finish": "oxide"},
    ]
    await invoke("forge_edit", **src, operations=ops, select_part="Missing", fail="FORGE_INVALID")
    dry = await invoke("forge_edit", **src, operations=ops, select_part="@keep")
    assert dry["part"] == "Box1"
    assert dry["dry_run"] and dry["polygons"] == 10
    await invoke("forge_edit", **src, operations=ops, dry_run=False, fail="CONFIRM_REQUIRED")
    invalid = await invoke(
        "forge_edit",
        **src,
        operations=ops + [{"op": "transform", "part": "Box1", "scale": [0, 1, 1]}],
        dry_run=False,
        confirm=True,
        fail="FORGE_INVALID",
    )
    assert invalid["failed_index"] == 2 and "delta" in invalid["contract"]["allowed"]
    unsupported = await invoke(
        "forge_edit", **src, operations=[{"op": "box", "part": "Bad", "steps": 3}], fail="FORGE_INVALID"
    )
    assert unsupported["operation"] == "box"
    assert unsupported["contract"] == capabilities["operations"]["box"]
    assert (await invoke("forge_inspect"))["source_id"] == src["source_id"]
    await invoke("forge_edit", **{**src, "source_id": "0"}, operations=ops, fail="STALE_MODEL")
    changed = await invoke("forge_edit", **src, operations=ops, dry_run=False, confirm=True)
    assert changed["polygons"] == 10 and changed["version"] != src["version"]
    await invoke("forge_edit", **src, operations=ops, fail="STALE_VERSION")
    assert changed["guard"] == stamp(changed, True)
    reversed_edit = await invoke("history", action="undo")
    assert (await invoke("forge_inspect"))["polygons"] == 6
    assert reversed_edit["guard"]["source_id"] == src["source_id"]
    redone = await invoke("history", action="redo")
    short = await invoke("forge_inspect", model=changed["model"], guard_only=True)
    assert "parts" not in short and short["guard"] == redone["guard"] == stamp(short, True)
    assert (await invoke("forge_inspect"))["polygons"] == 10
    changed = await invoke("forge_inspect")
    await invoke("forge_view", **stamp(changed), view="Studio", part="Box1", face=4)
    await asyncio.sleep(0.6)
    await invoke("forge_capture", shot="02-agent")
    if desktop:
        desktop.inputs("Control_L+z")
        assert (await invoke("forge_inspect"))["polygons"] == 6
        desktop.inputs("Control_L+Shift_L+z")
        assert (await invoke("forge_inspect"))["polygons"] == 10
        desktop.inputs("2", (643, 537), "i")
        await invoke("history", action="undo", fail="HISTORY_CHANGED")
    else:
        await invoke(
            "forge_edit",
            **stamp(changed),
            operations=[{"op": "inset", "part": "Box1", "face": 4, "inset": 0.05}],
            dry_run=False,
            confirm=True,
        )
    final = await invoke("forge_inspect", part="Box1", limit=4)
    assert final["polygons"] == 14 and final["geometry"]["next_offset"] == 4, final
    panel = await invoke("forge_inspect", part="Box1")
    op = dict(capabilities["operations"]["rails"]["example_operations"][0])
    op.pop("steps", None)
    current = await invoke(
        "forge_edit", **panel["guard"], operations=[op], select_part="@keep", dry_run=False, confirm=True
    )
    assert current["part"] == "Box1"
    curve = [{"op": "rails", "part": "Housing", "replace": True, "steps": 4}]
    trial = await invoke("forge_edit", **current["guard"], operations=curve)
    modified = await invoke("forge_edit", **trial["guard"], operations=curve, dry_run=False, confirm=True)
    assert modified["triangles"] == trial["triangles"] and modified["triangles"] > current["triangles"]
    sample = await invoke("forge_inspect", part="Housing")
    assert sample["geometry"]["rails"]["steps"] == 4 and len(sample["geometry"]["vertices"]) == 36
    await invoke("forge_export", **sample["guard"], path="res://curved.glb", confirm=True)
    await invoke("history", action="undo")
    await invoke("history", action="undo")
    panel = await invoke("forge_inspect", part="Box1")
    final = panel
    assert panel["geometry"]["faces"][4]["indices"] == [12, 13, 14, 15], panel
    (out / "panel.json").write_text(json.dumps(panel["geometry"], indent=2))
    await invoke("capture", view="editor", width=1500, shot="03-human-resumed")
    if desktop:
        # Keep a deletable part in a saved scene. This test must catch accidental
        # whole-part deletion, not pass because just one part is protected.
        await invoke(
            "forge_edit",
            **stamp(final, True),
            operations=[{"op": "box", "part": "Spare", "at": [2, 0, 0]}],
            dry_run=False,
            confirm=True,
        )
        await invoke("scene", action="save", confirm=True)
        await invoke("select", paths=["Model1"])
        clean = await invoke("forge_inspect", part="Box1")
        assert len(clean["parts"]) == 2 and not (await invoke("status"))["unsaved"]
        await invoke("forge_view", **stamp(clean), view="Side", part="Box1", frame_part=True)
        for key, mode, field in [("2", "Face", "face"), ("3", "Edge", "edge"), ("4", "Vertex", "vertex")]:
            desktop.inputs(key, (507, 513), "Delete", "Tab", "Shift_L+Delete", (507, 513))
            same = await invoke("forge_inspect", part="Box1")
            assert same["selection"]["mode"] == mode and same["selection"][field] not in [-1, []], same
            assert same["geometry"] == clean["geometry"] and same["parts"] == clean["parts"], same
            assert stamp(same, True) == stamp(clean, True)
            assert not (await invoke("status"))["unsaved"]
        for activate in ["Delete", (1080, 697)]:
            await invoke("forge_view", **stamp(clean), part="Spare", frame_part=True)
            desktop.inputs("1", activate)
            deleted = await invoke("forge_inspect")
            assert [p["part"] for p in deleted["parts"]] == ["Box1"], deleted
            assert deleted["version"] != clean["version"] and (await invoke("status"))["unsaved"]
            desktop.inputs("Control_L+z")
            restored = await invoke("forge_inspect", part="Box1")
            assert restored["geometry"] == clean["geometry"] and restored["parts"] == clean["parts"], restored
            assert stamp(restored, True) == stamp(clean, True) and not (await invoke("status"))["unsaved"]
        # The typed MCP delete is still available and separately confirmed.
        final = await invoke(
            "forge_edit",
            **stamp(restored, True),
            operations=[{"op": "delete", "part": "Spare"}],
            dry_run=False,
            confirm=True,
        )
        assert len(final["parts"]) == 1
        print("PASS: component Delete is a no-op; Part Delete undoes cleanly.", flush=True)
    await invoke("forge_view", **stamp(final), part="Box1", edge=[0, 2], fail="FORGE_INVALID")
    await invoke("forge_view", **stamp(final), part="Box1", vertex=4)
    await invoke("forge_view", **stamp(final), part="Box1", edge=[0, 1])
    await invoke("forge_export", **stamp(final, True), path="res://asset.glb", fail="CONFIRM_REQUIRED")
    await invoke("forge_export", **stamp(final, True), path="res://../outside.glb", confirm=True, fail="BAD_PATH")
    await invoke(
        "forge_export", **stamp(final, True), path="res://addons/unsafe.glb", confirm=True, fail="FORGE_INVALID"
    )
    asset = await invoke("forge_export", **stamp(final, True), path="res://asset.glb", confirm=True)
    assert asset["round_trip"] and asset["triangles"] == final["triangles"]
    before = (project / "asset.glb").read_bytes()
    await invoke("forge_export", **stamp(final, True), path="res://asset.glb", confirm=True, fail="FORGE_INVALID")
    assert before == (project / "asset.glb").read_bytes()
    if opts.recipe:
        recipe = json.loads(opts.recipe.read_text())
        context = {**stamp(final), "model": label}
        batches = recipe["batches"] if isinstance(recipe, dict) else [recipe]
        for i, batch in enumerate(batches[:-1]):
            applied = await invoke(
                "forge_edit", operations=batch, create=i == 0, **context, dry_run=False, confirm=True
            )
            assert not applied["dry_run"]
            context = stamp(await invoke("forge_inspect", model=label), True)
        args = dict(operations=batches[-1], create=len(batches) == 1, **context)
        preview = await invoke("forge_edit", **args)
        assert preview["dry_run"]
        demo = await invoke("forge_edit", **args, dry_run=False, confirm=True)
        assert demo["triangles"] == preview["triangles"]
        (out / "stats.json").write_text(json.dumps(demo, indent=2))
        if label == "Vanta":
            data = await invoke("forge_inspect", model=label, part="Nose__Slot2")
            assert data["materials"]["OxideBrush"]["type"] == "Brushed"
            assert data["materials"]["PanelCoat"]["type"] == "PBR"
            assert (
                data["geometry"]["modifiers"]
                and data["geometry"]["modifiers"][0]["kind"] == "Array"
                and data["geometry"]["modifiers"][0]["count"] == 7
            )
            assert len(data["parts"]) < data["evaluated_shells"], data
            mirror = await invoke("forge_inspect", model=label, part="Fins__FrontRunner")
            assert mirror["geometry"]["modifiers"][0]["kind"] == "Mirror"
            count = data["triangles"]
            toggled = await invoke(
                "forge_edit",
                **stamp(data, True),
                operations=[
                    {
                        "op": "modifiers",
                        "part": "Nose__Slot2",
                        "stack": [{"kind": "Array", "count": 7, "offset": [0, 0, 0.039], "enabled": False}],
                    }
                ],
                dry_run=False,
                confirm=True,
            )
            assert toggled["evaluated_shells"] == data["evaluated_shells"] - 6
            await invoke("history", action="undo")
            demo = await invoke("forge_inspect", model=label)
            assert demo["triangles"] == count
            invalid = await invoke(
                "forge_edit",
                **stamp(demo, True),
                operations=[
                    {
                        "op": "modifiers",
                        "part": "Nose__Slot2",
                        "stack": [{"kind": "Array", "count": 12, "offset": [1, 0, 0]}] * 6,
                    }
                ],
                dry_run=False,
                confirm=True,
                fail="FORGE_INVALID",
            )
            assert invalid.get("hint")
            # Verify actual rendered shader output changes on the same camera and geometry.
            await invoke("forge_view", **stamp(demo), view="Studio", guides=False)
            await asyncio.sleep(0.45)
            await invoke("forge_capture", shot="Brushed-before")
            final_color = await invoke(
                "forge_edit",
                **stamp(demo, True),
                operations=[
                    {
                        "op": "material",
                        "part": "OxideBrush",
                        "params": {
                            "type": "Brushed",
                            "color": "0c717d",
                            "metallic": 0.55,
                            "roughness": 0.24,
                            "grain": 0.97,
                            "grain_scale": 128,
                        },
                    }
                ],
                dry_run=False,
                confirm=True,
            )
            assert final_color["triangles"] == count
            await asyncio.sleep(0.45)
            await invoke("forge_capture", shot="Brushed-live")
            assert (out / "Brushed-before.png").read_bytes() != (out / "Brushed-live.png").read_bytes()
            await invoke("history", action="undo")
            demo = await invoke("forge_inspect", model=label)
            assert demo["materials"]["OxideBrush"]["color"] == "484640"
        for view in ["Side", "Front", "Rear", "Top", "Studio"]:
            await invoke("forge_view", **stamp(demo), view=view, guides=False)
            await asyncio.sleep(0.45)
            await invoke("forge_capture", shot=label + "-" + view)
        await invoke("capture", view="editor", width=1500, shot=label + "-workspace")
        await invoke("forge_export", **stamp(demo, True), path="res://" + label + ".glb", confirm=True)
        shutil.copyfile(project / (label + ".glb"), out / (label + ".glb"))
        if label == "Cinder":
            # Wait for the real editor import and its progress dialog, not a
            # fixed number of frames. No extracted texture side files.
            meta = project / "Cinder.glb.import"
            for _ in range(120):
                if meta.exists() and "source_file=" in meta.read_text():
                    break
                await asyncio.sleep(0.25)
            assert "source_file=" in meta.read_text() and "gltf/embedded_image_handling=3" in meta.read_text()
            assert not list(project.glob("Cinder*.png"))
            await asyncio.sleep(0.5)
    await invoke("scene", action="save", confirm=True)
    await asyncio.sleep(1.0)
    assert "metadata/_cage_forge_v1" in (project / "lab.tscn").read_text()
    shutil.copyfile(project / "lab.tscn", out / "lab.tscn")
    for _ in range(120):
        if (project / "asset.glb.import").is_file():
            break
        await asyncio.sleep(0.25)
    assert (project / "asset.glb.import").is_file()
    machine = await invoke("graphics")
    prior = await invoke("forge_render")
    assert prior["renderer"] == machine["renderer"] and prior["trace_in_editor"] is False
    snapshot = await invoke("status")
    context = {"scene_id": snapshot["scene_id"], "version": snapshot["version"]}
    if desktop:
        desktop.inputs((1186, 96))
        assert (await invoke("forge_render"))["look"]["mode"] == "Render"
    mode = await invoke(
        "forge_render",
        **context,
        settings={
            "mode": "Render",
            "lighting": "Softbox" if opts.recipe and label == "Cinder" else "Warm",
            "shadows": True,
            "ground": True,
            "effects": True,
            "exposure": 0.3,
            "light_yaw": 30,
        },
    )
    assert mode["shadow_active"] and mode["ground_active"], mode
    assert mode["screen_effects_active"] == (mode["renderer"] == "forward_plus")
    await asyncio.sleep(0.6)
    await invoke("capture", view="editor", width=1500, shot="04-native-render")
    data = await invoke("forge_inspect")
    shot = {"model": data["model"], "source_id": data["source_id"], **context}
    await invoke("forge_shot", **shot, path="res://RenderShot.tscn", fail="CONFIRM_REQUIRED")
    await invoke("forge_shot", **shot, path="res://../escape.tscn", confirm=True, fail="BAD_PATH")
    r = await invoke(
        "forge_shot", **shot, path="res://RenderShot.tscn", trace=mode["runtime_trace_available"], confirm=True
    )
    assert r["runtime_trace_requested"] == mode["runtime_trace_available"], r
    b = (project / "RenderShot.tscn").read_bytes()
    assert b"Camera3D" in b and b"DirectionalLight3D" in b and b"_cage_forge_v1" not in b
    if opts.recipe and label == "Cinder":
        assert b"PanoramaSkyMaterial" in b and b"ImageTexture" in b and b"ShaderMaterial" not in b
    if opts.recipe and label == "Vanta":
        assert b'[sub_resource type="ShaderMaterial"' in b and b"shader_parameter/grain" in b

    if opts.recipe and label == "Cinder":
        await invoke("forge_render", **context, settings={"exposure": 0, "light_yaw": -34, "key": 1.12})
        await invoke("forge_shot", **shot, path="res://CinderStudio.tscn", trace=False, confirm=True)
        studio = (project / "CinderStudio.tscn").read_bytes()
        assert b"CagePathTracer3D" not in studio and b"PanoramaSkyMaterial" in studio
        shutil.copyfile(project / "CinderStudio.tscn", out / "CinderStudio.tscn")
    shutil.copyfile(project / "RenderShot.tscn", out / "RenderShot.tscn")
    await invoke("forge_shot", **shot, path="res://RenderShot.tscn", confirm=True, fail="FORGE_INVALID")
    await invoke("forge_render", **context, settings={"shadows": False, "ground": False})
    mode = await invoke("forge_render")
    assert not mode["shadow_active"] and not mode["ground_active"], mode
    fixed = await invoke("forge_view", **stamp(data), view="Side", frame_size=4, target=[0, 0.3, 0])
    assert (
        fixed["view"] == "Side"
        and max(abs(a - b) for a, b in zip(fixed["target"], [0, 0.3, 0])) < 1e-6
        and fixed["frame_size"] == 4
    ), fixed
    c = await invoke("forge_view", **fixed["guard"], view="Studio", frame_size=4, target=[0, 0.3, 0])
    assert c["camera"]["projection"] == "perspective" and c["frame_size"] == 4
    eye = [-4, 1.9, 3.2]
    view = await invoke("forge_view", **c["guard"], eye=eye, target=[0, 0.25, 0], fov=29, guides=False)
    assert max(abs(a - b) for a, b in zip(view["camera"]["eye"], eye)) < 1e-5
    await invoke("forge_view", **view["guard"], eye=eye, target=eye, fail="FORGE_INVALID")
    await invoke("forge_view", **view["guard"], azimuth=65, fail="FORGE_INVALID")
    photo = await invoke("forge_capture", width=1600, height=900, shot="05-custom")
    assert photo["offscreen"] and photo["camera"] == view["camera"] and photo["guard"] == view["guard"]
    image = (out / "05-custom.png").read_bytes()
    assert int.from_bytes(image[16:20], "big") == 1600 and int.from_bytes(image[20:24], "big") == 900
    assert len(image) > 11000, len(image)
    orbit = await invoke(
        "forge_view",
        **view["guard"],
        part=data["parts"][0]["part"],
        frame_part=True,
        azimuth=45,
        elevation=15,
        zoom=1.1,
    )
    assert abs(orbit["camera"]["azimuth"] - 45) < 1e-4
    assert abs(orbit["camera"]["elevation"] - 15) < 1e-4
    await asyncio.sleep(0.2)
    snap = await invoke("forge_capture", width=1920, shot="06-focus")
    assert snap["camera"] == orbit["camera"] and not snap["offscreen"]
    await invoke("forge_render", **context, settings={"mode": "Model"})
    post = await invoke("status")
    assert [post[k] for k in ["version", "unsaved"]] == [snapshot[k] for k in ["version", "unsaved"]], post

    # Paired mounted brackets and a curved housing. Exercise the reported
    # edge IDs, then round the adjacent chain as one undoable transaction.
    plate = {
        "op": "profile",
        "part": "Panel",
        "outline": [
            [-0.55, 0.410],
            [0.36, 0.410],
            [0.53, 0.47],
            [0.53, 0.62],
            [0.41, 0.671],
            [-0.45, 0.671],
            [-0.55, 0.611],
        ],
        "depth": 0.055,
        "at": [0, 0, 0.405],
    }
    mirror = {"op": "modifiers", "part": "Panel", "stack": [{"kind": "Mirror", "axis": "z"}]}
    housing = capabilities["operations"]["rails"]["example_operations"][0]
    source = await invoke(
        "forge_edit",
        model="Lantern",
        scene_id=post["scene_id"],
        version=post["version"],
        create=True,
        operations=[plate, mirror, housing],
        select_part="Panel",
        dry_run=False,
        confirm=True,
    )
    # Compare overlapping faces, then move one by seven millimeters.
    faces = [{"part": "Panel", "face": 1}, {"part": "Trim", "face": 1}]
    await invoke("forge_inspect", measure=faces, fail="FORGE_INVALID")
    duplicate = await invoke(
        "forge_edit",
        **source["guard"],
        operations=[{"op": "duplicate", "part": "Panel", "as": "Trim"}],
        dry_run=False,
        confirm=True,
    )
    near = await invoke("forge_inspect", measure=faces)
    assert near["measurement"]["near_coplanar_overlap"] and near["measurement"]["warning"]
    moved = await invoke(
        "forge_edit",
        **duplicate["guard"],
        operations=[{"op": "transform", "part": "Trim", "delta": [0, 0, 0.007]}],
        dry_run=False,
        confirm=True,
    )
    clear = await invoke("forge_inspect", measure=faces)
    assert abs(clear["measurement"]["signed_gap"] - 0.007) < 1e-5 and not clear["measurement"]["warning"]
    assert (await invoke("forge_inspect", measure=faces, tolerance=0.01))["measurement"]["warning"]
    await invoke(
        "forge_edit",
        **moved["guard"],
        operations=[{"op": "transform", "part": "Trim", "delta": [4, 0, -0.007]}],
        dry_run=False,
        confirm=True,
    )
    far = await invoke("forge_inspect", measure=faces)
    assert not far["measurement"]["projected_overlap"] and not far["measurement"]["warning"]
    for _ in range(3):
        restored = await invoke("history", action="undo")
    # MCP reversal itself appends an editor action: the mesh is back,
    # but a previous version must still fail rather than be silently reused.
    assert restored["guard"]["source_id"] == source["guard"]["source_id"]
    assert restored["guard"]["version"] != source["guard"]["version"]
    await invoke("forge_edit", **source["guard"], operations=[{"op": "box", "part": "Bad"}], fail="STALE_VERSION")
    source["guard"] = restored["guard"]
    single = {"op": "bevel", "part": "Panel", "edge": [11, 12], "width": 0.012, "segments": 3}
    trial = await invoke("forge_edit", **source["guard"], operations=[single])
    assert trial["bevels"][0]["segments"] == 3 and trial["triangles"] > source["triangles"]
    bevel = {
        "op": "bevel",
        "part": "Panel",
        "edges": [[10, 11], [11, 12]],
        "width": 0.012,
        "segments": 3,
        "finish": "steel",
    }
    invalid = await invoke(
        "forge_edit",
        **trial["guard"],
        operations=[{"op": "finish", "part": "Housing", "finish": "oxide"}, {**bevel, "edges": [[10, 11], [3, 4]]}],
        dry_run=False,
        confirm=True,
        fail="FORGE_INVALID",
    )
    assert invalid["failed_index"] == 1 and "connected" in invalid["hint"]
    assert (await invoke("forge_inspect", guard_only=True))["guard"] == source["guard"]
    await invoke("forge_edit", **trial["guard"], operations=[{**bevel, "width": 0.3}], fail="FORGE_INVALID")
    clamped = await invoke("forge_edit", **trial["guard"], operations=[{**bevel, "width": 0.3, "clamp": True}])
    assert clamped["bevels"][0]["clamped"] and clamped["bevels"][0]["width"] < 0.3
    await invoke(
        "forge_edit",
        **clamped["guard"],
        operations=[bevel],
        preview="part",
        dry_run=False,
        confirm=True,
        fail="FORGE_INVALID",
    )
    dry = await invoke("forge_edit", **clamped["guard"], operations=[bevel], preview="part", shot="07-fillet-draft")
    assert dry["guard"] == source["guard"] and dry["preview"] == "part"
    assert dry["bevels"][0]["edges"] == 2 and not dry["bevels"][0]["clamped"]
    complete = await invoke("forge_edit", **dry["guard"], operations=[bevel], dry_run=False, confirm=True)
    assert dry["triangles"] == complete["triangles"] and complete["max"] == source["max"]
    before = await invoke("history", action="undo")
    assert before["guard"]["source_id"] == source["guard"]["source_id"]
    after = await invoke("history", action="redo")
    assert after["guard"]["source_id"] == complete["guard"]["source_id"]
    panel = await invoke("forge_inspect", model="Lantern", part="Panel")
    assert sum(face["finish"] == "steel" for face in panel["geometry"]["faces"]) == 6
    (out / "fillet.json").write_text(json.dumps(panel["geometry"], indent=2))
    await invoke(
        "forge_view",
        **panel["guard"],
        view="Studio",
        part="Panel",
        frame_part=True,
        azimuth=33,
        elevation=22,
        guides=False,
    )
    await invoke("forge_capture", width=1280, height=800, shot="07-fillet")
    alt = await invoke(
        "forge_edit",
        **panel["guard"],
        operations=[{"op": "finish", "part": "Panel", "finish": "oxide"}],
        preview="camera",
        shot="07-camera",
    )
    assert alt["guard"] == panel["guard"] and alt["preview"] == "camera"
    assert (await invoke("forge_inspect", part="Panel"))["geometry"] == panel["geometry"]
    exported = await invoke("forge_export", **panel["guard"], path="res://lantern.glb", confirm=True)
    assert exported["round_trip"] and exported["triangles"] == complete["triangles"]
    await invoke("scene", action="save", confirm=True)


async def exercise_compact(session, project):
    """Native small-window regression; no semantic clicks or synthetic results."""
    await session.initialize()

    async def invoke(name, *, shot="compact", **args):
        reply = await session.call_tool(name, args)
        result = json.loads(reply.content[0].text)
        assert not reply.is_error, result
        if name == "capture":
            (out / (shot + ".png")).write_bytes(base64.b64decode(reply.content[1].data))
        return result

    current = await invoke("forge_inspect")
    await invoke(
        "forge_edit",
        **{**stamp(current), "model": "Compact"},
        create=True,
        operations=[{"op": "box", "part": "Panel"}],
        dry_run=False,
        confirm=True,
    )
    desktop = Desktop(1280, 720)
    desktop.inputs((894, 20))
    await invoke("capture", view="editor", width=1280, shot="workspace")
    if opts.fillet_x11:
        data = await invoke("forge_inspect", part="Panel")
        await invoke("forge_view", **data["guard"], view="Studio", part="Panel", edge=[0, 1], frame_part=True)
        await invoke("capture", view="editor", width=1280, shot="edge")
        desktop.inputs((1097, 426))
        await asyncio.sleep(0.7)
        await invoke("capture", view="editor", width=1280, shot="first")
        desktop.inputs((497, 410), (574, 412), (497, 413))
        desktop.inputs((580, 260), "Control_L+a", "4", "Return", (264, 451))
        await asyncio.sleep(0.7)
        await invoke("capture", view="editor", width=1280, shot="strip")
        assert (await invoke("forge_inspect", part="Panel"))["geometry"] == data["geometry"]
        desktop.inputs((501, 492))
        edited = await invoke("forge_inspect", part="Panel")
        assert edited["polygons"] == 6 + 2 * 4, edited
        desktop.inputs("Control_L+z")
        assert (await invoke("forge_inspect", part="Panel"))["geometry"] == data["geometry"]
        desktop.inputs("Control_L+Shift_L+z")
        assert (await invoke("forge_inspect", part="Panel"))["geometry"] == edited["geometry"]
        print("PASS 1280x720: add, remove, preview, apply and undo/redo a two-edge four-segment bevel.")
        return
    desktop.inputs((1100, 97))
    before = await invoke("forge_render")
    assert before["look"]["mode"] == "Render" and abs(before["look"]["key"] - 1.07) < 1e-8, before
    # Deliberately enter a non-.05 value. Compare UI entry, API report and
    # the actual light energy inside the scene saved by the native dialog.
    desktop.inputs((1197, 490), "Control_L+a", "1", "period", "0", "7", "3", "Return")
    after = await invoke("forge_render")
    assert abs(after["look"]["key"] - 1.073) < 1e-8, after
    img = await invoke("capture", view="editor", width=1280)
    assert img["source_size"] == [1280, 720], img
    # Focus the trace checkbox but return it to its original state.
    # Then activate the sticky Save action using Tab/Enter, not its mouse coordinates.
    desktop.inputs((1057, 574), (1057, 574), "Tab", "Return")
    desktop.inputs((795, 567))
    await asyncio.sleep(0.8)
    shot = project / "Compact_Shot.tscn"
    assert shot.is_file(), "Save dialog did not write the new scene at 1280×720"
    text = shot.read_text()
    assert 'type="Camera3D"' in text and 'type="DirectionalLight3D"' in text and "light_energy = 1.073" in text
    # Export action and secondary file dialog at the same size work with the mouse.
    desktop.inputs((972, 624), (795, 567))
    await asyncio.sleep(0.8)
    assert (project / "Compact.glb").read_bytes()[:4] == b"glTF"
    assert not (await invoke("status"))["playing"]
    print("PASS 1280x720: precise key, Tab/Enter Save, native TSCN and GLB present.", flush=True)

    desktop.inputs((1034, 97))
    a = await invoke("forge_inspect", model="Compact", part="Panel")
    await invoke(
        "forge_edit",
        **stamp(a, True),
        operations=[
            {
                "op": "modifiers",
                "part": "Panel",
                "stack": [{"kind": "Array", "count": 2, "offset": [4.0004, 0, -83.243215]}],
            },
            {
                "op": "material",
                "part": "Precision",
                "params": {
                    "type": "PBR",
                    "metallic": 0.4242421,
                    "roughness": 0.3729317,
                    "grain_scale": 83.243215,
                },
            },
            {"op": "finish", "part": "Panel", "finish": "Precision"},
        ],
        dry_run=False,
        confirm=True,
    )
    a = await invoke("forge_inspect", model="Compact", part="Panel")
    await invoke("forge_view", **stamp(a), view="Side", part="Panel")
    a = await invoke("forge_inspect", part="Panel")
    assert a["selection"]["view"] == a["selection"]["view_label"] == "Side", a
    desktop.inputs((1082, 615))
    await invoke("capture", view="editor", width=1280, shot="readable-modifiers")
    desktop.hover(900, 356)
    await invoke("capture", view="editor", width=1280, shot="exact-modifier-tooltip")
    # The single-row modifier popup is centered. Apply without changing any field.
    desktop.inputs((638, 440))
    b = await invoke("forge_inspect", part="Panel")
    assert stamp(b, True) == stamp(a, True) and b["geometry"] == a["geometry"], b
    desktop.inputs((1082, 615), (523, 356), "Control_L+a", "3", "Return", (638, 440))
    c = await invoke("forge_inspect", part="Panel")
    assert c["geometry"]["modifiers"] == [{"kind": "Array", "count": 3, "offset": [4.0004, 0.0, -83.243215]}], c
    assert c["version"] != a["version"]
    desktop.inputs((1183, 615))
    await invoke("capture", view="editor", width=1280, shot="readable-materials")
    desktop.inputs((638, 569))
    d = await invoke("forge_inspect", part="Panel")
    assert stamp(c, True) == stamp(d, True) and c["materials"] == d["materials"], d
    desktop.inputs((1183, 615), (466, 339), "Control_L+a", "0", "period", "5", "3", "Return", (638, 569))
    e = await invoke("forge_inspect", part="Panel")
    assert e["version"] != d["version"] and abs(e["materials"]["Precision"]["metallic"] - 0.53) < 1e-8, e
    assert e["materials"]["Precision"]["roughness"] == 0.3729317, e
    assert e["materials"]["Precision"]["grain_scale"] == 83.243215, e
    print(
        "PASS 1280x720: MCP view label follows camera; GUI no-op and one-field edits preserve exact modifiers/materials.",
        flush=True,
    )

    # Edit surface controls through the same popup users open at 720p.
    desktop.inputs((1099, 426))
    await invoke("capture", view="editor", width=1280, shot="surface")
    desktop.inputs((499, 180), "Control_L+a", "4", "5", "Return", (295, 216), (635, 330))
    e = await invoke("forge_inspect", part="Panel")
    assert e["geometry"]["shading"]["angle"] == 45 and e["geometry"]["shading"]["weighted"]
    desktop.inputs("Control_L+z")
    e = await invoke("forge_inspect", part="Panel")
    assert not e["geometry"]["shading"]["weighted"]
    operations = [
        {"op": "material", "part": "Cork", "params": {"type": "Hide", "color": "905b3f", "grain": 0.55}},
        {
            "op": "round",
            "part": "Panel",
            "face": 4,
            "width": 0.055,
            "distance": 0.04,
            "segments": 4,
            "finish": "Cork",
        },
        {"op": "shade", "part": "Panel", "angle": 38.4523344, "weighted": True, "uv_scale": 2.21},
        {
            "op": "tube",
            "part": "Cable",
            "path": [[0, 0.2, 0.11, 0.07123], [0.8, 0.5, 0.21, 0.05012344], [1.3, 1.1, 0.35, 0.05]],
            "finish": "Cork",
        },
        {
            "op": "modifiers",
            "part": "Cable",
            "stack": [{"kind": "Polar", "axis": "x", "count": 4, "origin": [0.0, 0.0012112, 0.0]}],
        },
    ]
    preview = await invoke("forge_edit", **stamp(e, True), operations=operations)
    assert preview["dry_run"]
    assert stamp(await invoke("forge_inspect"), True) == stamp(e, True)
    result = await invoke("forge_edit", **stamp(e, True), operations=operations, dry_run=False, confirm=True)
    assert result["evaluated_shells"] == 7
    cable = await invoke("forge_inspect", part="Cable")
    await invoke("forge_view", **stamp(cable), view="Studio", part="Cable")
    desktop.inputs((1167, 426))
    await invoke("capture", view="editor", width=1280, shot="path")
    desktop.inputs((745, 254), "Control_L+a", "0", "period", "0", "8", "Return", (604, 455))
    b = await invoke("forge_inspect", part="Cable")
    assert abs(b["geometry"]["tube"]["path"][0][3] - 0.08) < 1e-8
    assert b["geometry"]["tube"]["path"][1][3] == 0.05012344
    assert b["geometry"]["modifiers"] == cable["geometry"]["modifiers"]
    desktop.inputs((1082, 615))
    await invoke("capture", view="editor", width=1280, shot="polar")
    desktop.inputs((523, 223), "Control_L+a", "5", "Return", (631, 308))
    c = await invoke("forge_inspect", part="Cable")
    assert c["geometry"]["modifiers"][0]["count"] == 5
    assert c["geometry"]["modifiers"][0]["origin"][1] == 0.0012112
    panel = await invoke("forge_inspect", part="Panel")
    await invoke("forge_view", **stamp(panel), view="Side", part="Panel", face=1)
    desktop.inputs((1130, 426))
    await invoke("capture", view="editor", width=1280, shot="round")
    desktop.inputs((637, 475))
    changed = await invoke("forge_inspect", part="Panel")
    assert changed["polygons"] == panel["polygons"] + 36
    desktop.inputs("Control_L+z")
    assert (await invoke("forge_inspect"))["polygons"] == panel["polygons"]
    desktop.inputs("Control_L+Shift_L+z")
    final = await invoke("forge_inspect", part="Cable")
    assert final["polygons"] == changed["polygons"]
    # Matched loft sections, including an untouched high-precision coordinate.
    rails = {
        "op": "rails",
        "part": "Cowl",
        "sections": [
            {"x": -0.5, "yz": [[0.4, 0.2], [-0.25, 0.50123012], [-0.25, -0.5], [0.4, -0.2]]},
            {"x": 0.9, "yz": [[0.59, 0.2], [-0.25, 0.5], [-0.25, -0.5], [0.59, -0.2]]},
        ],
        "at": [0.2, 0.03, 0.25],
        "strips": ["Cork", "teal", "Cork", "ice"],
    }
    await invoke("forge_edit", **stamp(final, True), operations=[rails], dry_run=False, confirm=True)
    data = await invoke("forge_inspect", part="Cowl")
    await invoke("forge_view", **stamp(data), view="Studio", part="Cowl", frame_part=True)
    desktop.inputs((1167, 426))
    await invoke("capture", view="editor", width=1280, shot="rails")
    desktop.inputs((499, 236), (338, 313), "Control_L+a", "0", "period", "6", "Return")
    desktop.inputs((332, 197), "Control_L+a", "4", "Return", (655, 199))
    await asyncio.sleep(1)
    await invoke("capture", view="editor", width=1280, shot="rails-preview")
    assert (await invoke("forge_inspect", part="Cowl"))["geometry"] == data["geometry"]
    desktop.inputs((523, 520))
    edited = await invoke("forge_inspect", part="Cowl")
    source = edited["geometry"]["rails"]
    assert len(source["sections"]) == 3 and abs(source["sections"][1]["yz"][0][0] - 0.6) < 1e-8
    assert source["steps"] == 4 and len(edited["geometry"]["vertices"]) == 36
    assert source["sections"][0]["yz"][1][1] == 0.50123012
    assert source["at"] == rails["at"] and source["strips"] == rails["strips"]
    desktop.inputs("Control_L+z")
    restored = await invoke("forge_inspect", part="Cowl")
    assert restored["geometry"] == data["geometry"]
    desktop.inputs("Control_L+Shift_L+z")
    final = await invoke("forge_inspect", part="Cowl")
    assert final["geometry"] == edited["geometry"]
    print("PASS rail midpoint, GUI Y edit, preserved station, strips, transform and undo/redo.", flush=True)
    await invoke("scene", action="save", confirm=True)
    await invoke("forge_export", **stamp(final, True), path="res://updated.glb", confirm=True)
    shutil.copyfile(project / "lab.tscn", out / "updated.tscn")
    shutil.copyfile(project / "updated.glb", out / "updated.glb")
    print("PASS typed + GUI edited tubes, polar, normals, rolled face and portable PBR", flush=True)


async def main():
    with tempfile.TemporaryDirectory() as temp:
        project = Path(temp) / "studio"
        project.mkdir()
        (project / "project.godot").write_text("""config_version=5
[application]
config/name="Forge Lab"
run/main_scene="res://lab.tscn"
[editor_plugins]
enabled=PackedStringArray("res://addons/cage_forge/plugin.cfg","res://addons/freecager_mcp/plugin.cfg")
[rendering]
renderer/rendering_method="gl_compatibility"
""")
        (project / "lab.tscn").write_text('[gd_scene format=3]\n\n[node name="ModelLab" type="Node3D"]\n')
        if opts.studio_regressions:
            for name in ("Walker.tscn", "Linnet.tscn", "Kiln.tscn"):
                shutil.copyfile(opts.studio_regressions / name, project / name)
        for extra in [[], ["--forge"]]:
            subprocess.run([sys.executable, HERE / "install.py", "--project", project, *extra], check=True)
        params = StdioServerParameters(
            command=sys.executable, args=[str(HERE / "server.py"), "--project", str(project)]
        )
        phases = ["studio"] if opts.studio_regressions else (
            ["compact"] if opts.compact_x11 or opts.fillet_x11 else ["fresh", "reopen", "readonly"]
        )
        for phase in phases:
            env = dict(
                os.environ,
                HOME=temp,
                XDG_CONFIG_HOME=temp + "/config",
                XDG_CACHE_HOME=temp + "/cache",
                XDG_DATA_HOME=temp + "/data",
                FREECAGER_MCP_PERMISSIONS="" if phase == "readonly" else "edit",
            )
            log = out / (phase + ".log")
            marker = project / ".godot/freecager_mcp/editor/session"
            baseline = marker.stat().st_mtime_ns if marker.exists() else 0
            if baseline:
                # A terminated editor leaves its exclusive heartbeat valid for 10s.
                await asyncio.sleep(10.2)
            with log.open("w") as stream:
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
                        *(["--", "--cage-forge-linked-preview"] if opts.linked_drafts else []),
                    ],
                    env=env,
                    stdout=stream,
                    stderr=subprocess.STDOUT,
                )
                try:
                    for _ in range(300):
                        if marker.exists() and marker.stat().st_mtime_ns > baseline:
                            break
                        assert editor.poll() is None, log.read_text()
                        await asyncio.sleep(0.1)
                    else:
                        raise RuntimeError(log.read_text())
                    await asyncio.sleep(2.6)
                    async with stdio_client(params) as (read, write):
                        async with ClientSession(read, write) as session:
                            if opts.compact_x11 or opts.fillet_x11:
                                await exercise_compact(session, project)
                            else:
                                await exercise(session, project, phase)
                finally:
                    editor.terminate()
                    editor.wait(timeout=12)
            assert "SCRIPT ERROR:" not in log.read_text(), log.read_text()
        if not (opts.compact_x11 or opts.fillet_x11):
            print("PASS", calls, "stdio calls", flush=True)


if __name__ == "__main__":
    asyncio.run(main())
