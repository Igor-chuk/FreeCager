"""Typed scene edits. Discriminated operations keep tool discovery useful on clients with small contexts."""

from __future__ import annotations

from typing import Annotated, Any, Literal

from mcp import types as t
from pydantic import BaseModel, ConfigDict, Field

Offset = Annotated[int, Field(ge=0)]
Limit = Annotated[int, Field(ge=1, le=300)]


class Operation(BaseModel):
    model_config = ConfigDict(extra="forbid")
    op: Literal[
        "add",
        "set",
        "instance",
        "copy",
        "move",
        "rename",
        "remove",
        "script",
        "connect",
        "disconnect",
        "group",
        "ungroup",
        "animation",
        "animation_key",
        "trace",
        "mirror",
        "resource",
    ]
    chain: list[str] | None = Field(
        None,
        description="For resource: copy-on-write chain, e.g. ['mesh','material']; updates only this node, not external originals.",
    )
    mode: Literal["inherit", "auto", "off", "reflections", "path"] | None = Field(
        None, description="trace on root: FreeCager scene policy"
    )
    enabled: bool | None = Field(None, description="mirror on MeshInstance3D")
    path: str = Field(
        ".", description="Existing relative path. For add/instance: parent. For animation: AnimationPlayer."
    )
    name: str | None = Field(None, description="New node, group, or clip name")
    type: str | None = Field(None, description="Node class for add, e.g. MeshInstance3D, Label, Area2D")
    properties: dict[str, Any] | None = Field(
        None,
        description="Inspector values. Typed JSON arrays, {node:'relative/path'}, vector arrays, hex colors, {resource:'res://…'} or {new:'BoxMesh',properties:{…}}.",
    )
    resource: str | None = Field(None, description="res:// path for instance or script")
    parent: str | None = Field(None, description="Destination for move, local transform retained")
    index: int | None = None
    target: str | None = Field(None, description="Relative destination for signal")
    signal: str | None = None
    method: str | None = None
    duration: float | None = None
    loop: bool | None = None
    track: int | None = Field(None, ge=0)
    key_index: int | None = Field(None, ge=0)
    key_action: Literal["insert", "update", "remove"] | None = None
    key_value: Any = None
    time: float | None = Field(None, ge=0)
    replace: bool = Field(False, description="Explicitly replace an existing built-in clip and its value tracks")
    tracks: list[dict] | None = Field(
        None, description="Value tracks: [{path:'Actor',property:'position',keys:[[0,[0,0]],[1,[20,0]]]}]"
    )


def register(server, call):
    @server.tool()
    async def scene(
        action: Literal["open", "create", "save"],
        path: str = "",
        root_type: str = "Node3D",
        root_name: str = "World",
        confirm: bool = False,
        scene_id: str = "",
        version: int | None = None,
    ) -> t.CallToolResult:
        """Open a res:// scene tab, create a NEW .tscn and open it, or save the active scene (confirm=true, optional new path). Poll status after switching. Pass scene_id and version for optimistic checks."""
        return await call("scene", locals())

    @server.tool()
    async def edit(
        changes: Annotated[list[Operation], Field(min_length=1, max_length=128)],
        label: str = "Scene edit",
        dry_run: bool = False,
        scene_id: str = "",
        version: int | None = None,
    ) -> t.CallToolResult:
        """Preflight on a detached native copy, then apply one live undo entry if reversible. Supply scene_id and version. Later steps may reference earlier nodes. dry_run never touches live state. Example: [{op:'add',type:'Node2D',name:'Player',properties:{position:[80,30]}}]. Explicitly save afterwards."""
        args = locals().copy()
        args["changes"] = [c.model_dump(exclude_none=True) for c in changes]
        return await call("edit", args)

    @server.tool()
    async def history(
        action: Literal["undo", "redo"], scene_id: str = "", version: int | None = None
    ) -> t.CallToolResult:
        """Reverse or restore the latest contiguous MCP edit as a native compensating editor action. Won't undo someone else's work."""
        return await call("history", locals())

    @server.tool()
    async def select(paths: list[str]) -> t.CallToolResult:
        """Select nodes in the live editor. A single path also opens its Inspector. Empty list clears selection."""
        return await call("select", locals())

    @server.tool()
    async def snapshot(
        action: Literal["record", "diff"], name: str = "before", offset: Offset = 0, limit: Limit = 80
    ) -> t.CallToolResult:
        """Record a named in-memory scene baseline, or compare current nodes and stored Inspector fields against it."""
        return await call("snapshot", locals())

    @server.tool()
    async def asset(
        action: Literal["inspect", "create", "patch_shared"],
        path: str,
        type: str = "StandardMaterial3D",
        properties: dict = {},
        resource_chain: list[str] = [],
        query: str = "",
        offset: Offset = 0,
        limit: Limit = 70,
        expected_sha256: str = "",
        confirm: bool = False,
    ) -> t.CallToolResult:
        """Inspect a project resource or create a NEW res://*.tres. Shared patch is explicit, guarded by confirmation, SHA and clean cached state; it affects all uses. For a local undoable change use edit resource. Assign via edit {resource:'res://…'}. Resource creation persists immediately."""
        return await call("asset", locals())
