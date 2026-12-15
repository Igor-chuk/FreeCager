"""Resource discovery, constrained project settings, InputMap and trusted script authoring."""
from typing import Annotated, Any, Literal

from mcp import types as t
from pydantic import Field


def register(server, call):
    @server.tool()
    async def files(action: Literal["list","search","rescan","reimport"] = "list", query: str = "",
                    base: str = "res://", paths: list[str] = [], offset: int = 0, limit: int = 80,
                    file_offset: int = 0) -> t.CallToolResult:
        """Browse EditorFileSystem by path/type, search project source text by substring, rescan, or reimport existing paths. Search pages use next_offset; after a chunk, use next_file_offset with offset=0."""
        return await call("files",locals(), timeout=60)

    @server.tool()
    async def folder(path: str) -> t.CallToolResult:
        """Create a new project subfolder under an existing directory and request a scan."""
        return await call("folder",locals())

    @server.tool()
    async def dependencies(path: str) -> t.CallToolResult:
        """List direct dependencies of a res:// asset on disk via FreeCager's ResourceLoader."""
        return await call("dependencies",locals())

    @server.tool()
    async def source(action: Literal["tabs","read","open","validate","write"], path: str = "",
                     text: str = "", expected_sha256: str = "",
                     line: Annotated[int, Field(ge=1)] = 1,
                     count: Annotated[int, Field(ge=1,le=500)] = 120) -> t.CallToolResult:
        """Active CodeEdit buffer, disk source, jump to a line, check .gd/.cager, or explicitly write trusted game source. No shell/eval. Existing files require a hash from read and closed tabs. GDScript/Cager/shader/native source; no native build. Check logs after import."""
        return await call("source",locals())

    @server.tool()
    async def settings(action: Literal["list","set"] = "list", query: str = "", key: str = "",
                       value: Any = None, offset: int = 0, limit: int = 80,
                       expected_sha256: str = "", confirm: bool = False) -> t.CallToolResult:
        """Browse game/RT/physics/display/InputMap settings. To set one, read settings first and confirm saving the WHOLE project config with its SHA. Some changes take effect after restart."""
        return await call("settings",locals())

    @server.tool()
    async def bindings(name: str, keys: list[str] = [], mouse: list[int] = [], gamepad: list[int] = [],
                       deadzone: Annotated[float, Field(ge=0,le=1)] = .5,
                       expected_sha256: str = "", confirm: bool = False) -> t.CallToolResult:
        """Create or replace one custom InputMap action for the next run. Physical key names, mouse and gamepad button indices. Read settings(query='input/') then confirm saving the full project config."""
        return await call("bindings",locals())
