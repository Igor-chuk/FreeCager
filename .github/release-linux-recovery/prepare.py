from pathlib import Path
p = Path("tests/forge_editor.py")
s = p.read_text()
s = s.replace('parser.add_argument("--recipe", type=Path)',
              'parser.add_argument("--version-ui", action="store_true")\nparser.add_argument("--recipe", type=Path)')
a=s.index("    desktop.inputs((894, 20))", s.index("async def exercise_compact"))
b=s.index("    desktop.inputs((1100, 97))",a)
s=s[:a]+'''    if opts.fillet_x11:
        data = await invoke("forge_inspect", part="Panel")
        await invoke("forge_view", **data["guard"], view="Studio", part="Panel", edge=[0, 1], frame_part=True)
        await invoke("capture", view="editor", width=1280, shot="edge")
        # These are actual screen bounds of visible Godot controls, not click
        # injection through MCP/editor internals. Physical root size and editor
        # theme can move every control even inside the same 1280x720 window.
        async def layout(predicate, description):
            for _ in range(120):
                try:
                    items = json.loads((project / ".godot/release_layout.json").read_text())
                    found = [item for item in items if predicate(item)]
                    if len(found) == 1:
                        return found[0]
                except (FileNotFoundError, json.JSONDecodeError):
                    pass
                await asyncio.sleep(0.05)
            raise AssertionError(f"Expected exactly one visible {description}. See UI captures.")

        if opts.version_ui:
            expected = os.environ["FREECAGER_VERSION"]
            item = await layout(
                lambda item: item["version_button"] and item["text"] == f"FreeCager · {expected}",
                f"editor footer version {expected}",
            )
            (out / "version-ui.json").write_text(json.dumps(item), encoding="utf-8")
            await invoke("capture", view="editor", width=1280, shot="version-ui")
            print("PASS visible native editor version:", item["text"], flush=True)
            return

        async def click(text):
            item = await layout(lambda item: item["text"] == text and item["enabled"], repr(text))
            x, y, w, h = item["rect"]
            assert 0 < x + w / 2 < 1280 and 0 < y + h / 2 < 720, item
            desktop.inputs((round(x + w / 2), round(y + h / 2)))

        async def route(number):
            await layout(
                lambda item: item["text"].startswith(f"{number} edge") and " / " in item["text"],
                f"{number}-edge route",
            )

        await click("Fillet…")
        await route(1)
        await invoke("capture", view="editor", width=1280, shot="first")
        await click("Add edge")
        await route(2)
        await click("Remove last")
        await route(1)
        await click("Add edge")
        await route(2)
        await click("input:Segments")
        desktop.inputs("Control_L+a", "4", "Return")
        await click("Show source chain + next edge in gold")
        await invoke("capture", view="editor", width=1280, shot="strip")
        await layout(lambda item: "20 vertices • 36 triangles" in item["text"], "rendered preview count")
        before_commit = await invoke("forge_inspect", part="Panel")
        assert before_commit["geometry"] == data["geometry"] and before_commit["guard"] == data["guard"]
        await click("Apply fillet")
        edited = await invoke("forge_inspect", part="Panel")
        assert edited["polygons"] == 6 + 2 * 4 and edited["version"] != data["version"], edited
        desktop.inputs("Control_L+z")
        assert (await invoke("forge_inspect", part="Panel"))["geometry"] == data["geometry"]
        desktop.inputs("Control_L+Shift_L+z")
        assert (await invoke("forge_inspect", part="Panel"))["geometry"] == edited["geometry"]
        print("PASS 1280x720: add, remove, preview, apply and undo/redo a two-edge four-segment bevel.")
        return
    desktop.inputs((894, 20))
    await invoke("capture", view="editor", width=1280, shot="workspace")
'''+s[b:]
a=s.index('        for extra in [[], ["--forge"]]:',s.index("async def main"))
s=s[:a]+'''        if opts.fillet_x11:
            qa = project / "addons/release_layout_qa"
            qa.mkdir(parents=True)
            (qa / "plugin.cfg").write_text(
                '[plugin]\\nname="Test-only layout observer"\\nscript="observer.gd"\\n', encoding="utf-8"
            )
            (qa / "observer.gd").write_text((HERE / "tests" / "release_layout_qa.gd").read_text(), encoding="utf-8")
            config = project / "project.godot"
            config.write_text(config.read_text().replace(
                '"res://addons/freecager_mcp/plugin.cfg")',
                '"res://addons/freecager_mcp/plugin.cfg","res://addons/release_layout_qa/plugin.cfg")',
            ), encoding="utf-8")
'''+s[a:]
# Labels in the fixture use the same English strings as the release.
s=s.replace('                        "--audio-driver",','                        "--language", "en",\n                        "--audio-driver",',1)
s = s.replace("if opts.fillet_x11:", "if opts.fillet_x11 or opts.version_ui:")
s = s.replace("opts.compact_x11 or opts.fillet_x11", "opts.compact_x11 or opts.fillet_x11 or opts.version_ui")
p.write_text(s, encoding="utf-8")

