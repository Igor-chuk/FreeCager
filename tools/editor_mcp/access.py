"""Query the editor's actual API and turn images into actionable scene coordinates."""

from typing import Annotated, Literal

from mcp import types as t
from pydantic import Field

Limit = Annotated[int, Field(ge=1, le=200)]
Offset = Annotated[int, Field(ge=0)]


def register(server, call):
    @server.tool()
    async def api(
        type: str,
        section: Literal["properties", "signals", "methods", "constants"] = "properties",
        query: str = "",
        inherited: bool = True,
        offset: Offset = 0,
        limit: Limit = 60,
    ) -> t.CallToolResult:
        """Learn class properties, method signatures, signals or enums in this running fork via ClassDB. No method execution. Use classes to discover names."""
        return await call("api", locals())

    @server.tool()
    async def preview(
        path: str, resource_chain: list[str] = [], width: Annotated[int, Field(ge=64, le=768)] = 384
    ) -> t.CallToolResult:
        """PNG of a mesh or texture. Use a project asset, a MeshInstance3D path, or follow a chain e.g. ['texture'] on a Sprite2D."""
        return await call("preview", locals(), timeout=30)

    @server.tool()
    async def layout(
        path: str, index: Annotated[int, Field(ge=0, le=3)] = 0, target: Literal["editor", "game"] = "editor"
    ) -> t.CallToolResult:
        """Locate a node in editor/game viewport pixels. UI corners and center for clicks, 2D transforms, 3D world position, bounds and camera projection. Coordinates use unscaled viewport pixels."""
        return await call("layout", locals(), target)

    @server.tool()
    async def focus(path: str) -> t.CallToolResult:
        """Select and center a 2D/3D node using FreeCager's Scene dock focus action (viewport 0 for 3D). No synthetic OS input. Capture the next frame to see the result."""
        return await call("focus", locals())

    @server.tool()
    async def zoom2d(factor: Annotated[float, Field(ge=0.125, le=8)]) -> t.CallToolResult:
        """Set editor 2D zoom via the native visible zoom control; 1=100%. Use focus to center a node."""
        return await call("zoom2d", locals())

    @server.tool()
    async def clip(
        path: str, name: str = "", track: int = -1, offset: Offset = 0, limit: Limit = 70
    ) -> t.CallToolResult:
        """Inspect AnimationPlayer clips. Supply name for tracks, name and track index for keys/times."""
        return await call("clip", locals())
