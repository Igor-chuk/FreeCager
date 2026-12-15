"""Launch a disposable fixture using the real editor, then drive it over stdio MCP."""
from __future__ import annotations

import argparse
import asyncio
import base64
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from mcp import ClientSession, StdioServerParameters, stdio_client

HERE = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("editor", type=Path)
parser.add_argument("--output", type=Path, default=Path("evidence"))
opts = parser.parse_args()
out = opts.output.resolve()
out.mkdir(parents=True, exist_ok=True)


async def exercise(session):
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
        if name == "capture" and not fail:
            png = base64.b64decode(reply.content[1].data)
            assert png.startswith(b"\x89PNG") and len(png) > 400
            (out / (args["view"] + ".png")).write_bytes(png)
        return data

    state = await invoke("status")
    assert state["root"] == "Lab" and state["rt"]["cage"] is not None, state
    assert (await invoke("tree"))["total"] == 2
    await invoke("inspect", path="Welcome", query="text")
    await invoke("classes", query="Cage")
    await invoke("graphics")
    await invoke("capture", view="editor")
    await invoke("capture", view="3d")
    await invoke("workspace", screen="2D")
    await asyncio.sleep(.8)
    await invoke("capture", view="2d")
    await invoke("snapshot", action="record")
    await invoke("edit", changes=[{"op":"add","name":"Invalid","type":"Label"},{"op":"set","path":"Invalid","properties":{"missing":42}}], fail="INVALID_VALUE")
    assert (await invoke("tree"))["total"] == 2
    await invoke("edit", changes=[{"op":"set","path":"Welcome","properties":{"text":"Draft"}}],dry_run=True)
    assert (await invoke("snapshot",action="diff"))["total"] == 0
    await invoke("edit",changes=[{"op":"add","type":"Button","name":"Go","properties":{"text":"Start","position":[60,50]}},
                                  {"op":"group","path":"Go","name":"hud"},
                                  {"op":"add","type":"AnimationPlayer","name":"Anim"},
                                  {"op":"animation","path":"Anim","name":"jump","duration":1,"tracks":[{"path":"Go","property":"position","keys":[[0,[60,50]],[1,[60,90]]]}]}],
                 scene_id=state["scene_id"],version=state["version"])
    assert (await invoke("snapshot", action="diff"))["total"] >= 2
    await invoke("select", paths=["Go"])
    await invoke("history", action="undo")
    assert (await invoke("tree"))["total"] == 2
    await invoke("history", action="redo")
    assert (await invoke("tree"))["total"] == 4
    await invoke("scene", action="save", confirm=True)
    await invoke("scene", action="create", path="res://world.tscn")
    await asyncio.sleep(.8)
    assert (await invoke("status"))["root"] == "World"
    await invoke("asset",action="create",path="res://gold.tres",properties={"albedo_color":"#edc445","metallic":.85})
    await invoke("edit",changes=[{"op":"add","type":"MeshInstance3D","name":"Mirror","properties":{"mesh":{"new":"BoxMesh","properties":{"material":{"resource":"res://gold.tres"}}}}},
                                  {"op":"add","type":"Camera3D","name":"Eye","properties":{"position":[0,0,4]}},
                                  {"op":"add","type":"DirectionalLight3D","name":"Sun"},
                                  {"op":"add","type":"CageWaterSurface3D","name":"Sea","properties":{"position":[0,-1,0]}}])
    await invoke("inspect", path="Mirror", resource_chain=["mesh","material"],query="metallic")
    await invoke("scene",action="save",confirm=True)
    await invoke("workspace", screen="3D")
    await asyncio.sleep(.8)
    await invoke("capture", view="3d")
    await invoke("logs", errors_only=True)
    await invoke("play",action="current")
    await asyncio.sleep(4)
    game = await invoke("runtime")
    assert game["scene"] == "res://world.tscn"
    await invoke("tree",target="game")
    await invoke("graphics",target="game")
    await invoke("input",kind="key",name="A")
    await invoke("capture",view="game")
    await invoke("runtime",action="pause")
    assert (await invoke("runtime",action="resume"))["paused"] is False
    await invoke("performance")
    await invoke("logs",target="game",errors_only=True)
    await invoke("play",action="stop")
    await asyncio.sleep(.8)


async def main():
    with tempfile.TemporaryDirectory() as temp:
        sandbox = Path(temp)
        project = sandbox / "demo"
        shutil.copytree(HERE / "tests" / "fixture", project)
        subprocess.run([sys.executable, HERE / "install.py", "--project", project], check=True)
        with (project / "project.godot").open("a") as f:
            f.write('\n[editor_plugins]\nenabled=PackedStringArray("res://addons/freecager_mcp/plugin.cfg")\n'
                    '\n[autoload]\nFreeCagerDebugProbe="*res://addons/freecager_mcp/probe.gd"\n')
        env = dict(os.environ, HOME=temp, XDG_CONFIG_HOME=temp+"/config", XDG_CACHE_HOME=temp+"/cache",
                   XDG_DATA_HOME=temp+"/data", FREECAGER_MCP_PERMISSIONS="edit,play,code")
        params = StdioServerParameters(command=sys.executable, args=[str(HERE/"server.py"), "--project", str(project)])
        with (out / "editor.log").open("w") as log:
            editor = subprocess.Popen([opts.editor.resolve(), "--editor", "--path", project, "--audio-driver", "Dummy",
                                       "--rendering-method", "gl_compatibility", "--single-window", "res://lab.tscn"],
                                      env=env, stdout=log, stderr=subprocess.STDOUT)
            try:
                for _ in range(250):
                    if (project/".godot/freecager_mcp/editor/session").exists():
                        break
                    if editor.poll() is not None:
                        raise RuntimeError("Editor stopped early. Check editor.log")
                    await asyncio.sleep(.10)
                else:
                    raise RuntimeError("Plugin did not register; check editor.log")
                await asyncio.sleep(2)
                async with stdio_client(params) as (read, write):
                    async with ClientSession(read, write) as session:
                        try:
                            await exercise(session)
                        finally:
                            await session.call_tool('play', {'action': 'stop'})
                            await asyncio.sleep(.8)
                print("PASS")
            finally:
                editor.terminate()
                editor.wait(timeout=12)


if __name__ == "__main__":
    asyncio.run(main())
