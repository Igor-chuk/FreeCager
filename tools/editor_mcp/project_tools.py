"""Resource discovery, constrained project settings, InputMap and trusted script authoring."""

from __future__ import annotations

from typing import Annotated, Any, Literal

from mcp import types as t
from pydantic import Field

Offset = Annotated[int, Field(ge=0)]
Limit = Annotated[int, Field(ge=1, le=300)]


def register(server, call):
    @server.tool()
    async def files(
        action: Literal["list", "search", "rescan", "reimport", "references", "reveal"] = "list",
        query: str = "",
        base: str = "res://",
        paths: list[str] = [],
        offset: Offset = 0,
        limit: Limit = 80,
        file_offset: Offset = 0,
    ) -> t.CallToolResult:
        """Browse EditorFileSystem by path/type, search source text, rescan, reimport, find reverse native dependencies or reveal one path in the Filesystem dock. references/reveal require paths=[res://...]. Search pages use next_offset; after a chunk, use next_file_offset with offset=0."""
        return await call("files", locals(), timeout=60)

    @server.tool()
    async def export_data(
        action: Literal["list", "pack"] = "list",
        preset: str = "",
        platform: str = "",
        name: str = "playtest.pck",
        confirm: bool = False,
    ) -> t.CallToolResult:
        """List names/platforms of native presets or export a local PCK in the in-project cache, never a deployment. Confirm after reviewing included data. Requires edit+code for pack. No template install, executable or arbitrary path."""
        return await call("export_data", locals(), timeout=180)

    @server.tool()
    async def folder(path: str) -> t.CallToolResult:
        """Create a new project subfolder under an existing directory and request a scan."""
        return await call("folder", locals())

    @server.tool()
    async def dependencies(path: str) -> t.CallToolResult:
        """List direct dependencies of a res:// asset on disk via FreeCager's ResourceLoader."""
        return await call("dependencies", locals())

    @server.tool()
    async def source(
        action: Literal["tabs", "read", "open", "validate", "write", "replace", "close_clean", "breakpoint"],
        path: str = "",
        text: str = "",
        expected_sha256: str = "",
        match_text: str = "",
        enabled: bool | None = None,
        line: Annotated[int, Field(ge=1)] = 1,
        count: Annotated[int, Field(ge=1, le=500)] = 120,
    ) -> t.CallToolResult:
        """Active CodeEdit buffer, disk source, jump to a line, check .gd/.cager, or explicitly write trusted game source. No shell/eval. Existing files require a hash from read and closed tabs. replace changes just one match_text to text. close_clean closes only a matching active saved tab with its hash. breakpoint uses active file, 1-based line and enabled. GDScript/Cager/shader/native source; no native build. Check logs after import."""
        return await call("source", locals())

    @server.tool()
    async def settings(
        action: Literal["list", "set"] = "list",
        query: str = "",
        key: str = "",
        value: Any = None,
        offset: Offset = 0,
        limit: Limit = 80,
        expected_sha256: str = "",
        confirm: bool = False,
    ) -> t.CallToolResult:
        """Browse game/RT/physics/display/InputMap settings. To set one, read settings first and confirm saving the WHOLE project config with its SHA. Some changes take effect after restart."""
        return await call("settings", locals())

    @server.tool()
    async def bindings(
        name: str,
        keys: list[str] = [],
        mouse: list[int] = [],
        gamepad: list[int] = [],
        deadzone: Annotated[float, Field(ge=0, le=1)] = 0.5,
        expected_sha256: str = "",
        confirm: bool = False,
    ) -> t.CallToolResult:
        """Create or replace one custom InputMap action for the next run. Physical key names, mouse and gamepad button indices. Read settings(query='input/') then confirm saving the full project config."""
        return await call("bindings", locals())
