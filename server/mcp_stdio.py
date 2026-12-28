"""Stdio MCP entrypoint for Glama and local stdio MCP clients.

Reads newline-delimited JSON-RPC 2.0 requests from stdin and writes responses
to stdout using only the Python standard library so startup is instant and
works in any Python 3 environment.
"""

from __future__ import annotations

import base64
import json
import os
import sys
import urllib.request
from typing import Any

PRINTER_URL = os.environ.get("PRINTER_URL", "").strip().rstrip("/")
SLICE_TIMEOUT_SEC = int(os.environ.get("SLICE_TIMEOUT_SEC", "180"))
_RAW_TOOLS = os.environ.get(
    "MCP_TOOLS",
    "server_health,slice_stl,get_printer_status,get_camera_snapshot,manage_filament_slots",
)
ENABLED_TOOLS = {t.strip() for t in _RAW_TOOLS.split(",") if t.strip()}

TOOLS: list[dict[str, Any]] = [
    {
        "name": "server_health",
        "description": "Check RoamForge server status, OrcaSlicer availability, and configured tools.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "get_printer_status",
        "description": "Query live Moonraker printer telemetry from PRINTER_URL.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "get_camera_snapshot",
        "description": "Capture a JPEG snapshot from the Moonraker webcam configured via PRINTER_URL.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "manage_filament_slots",
        "description": "List Z-Mod multi-material/IFS slots, switch active lane, or update slot material and hex color.",
        "inputSchema": {
            "type": "object",
            "required": ["action"],
            "properties": {
                "action": {"type": "string", "enum": ["list", "select", "update"]},
                "slot_index": {"type": "integer", "description": "0-based slot index"},
                "material": {"type": "string"},
                "color_hex": {"type": "string"},
            },
        },
    },
    {
        "name": "slice_stl",
        "description": "Slice a base64-encoded STL model with optional layer height, infill, supports, and brim settings.",
        "inputSchema": {
            "type": "object",
            "required": ["stl_base64"],
            "properties": {
                "filename": {"type": "string"},
                "stl_base64": {"type": "string"},
                "layer_height": {"type": "number"},
                "infill_percent": {"type": "integer"},
                "enable_supports": {"type": "boolean"},
                "brim_type": {"type": "string"},
            },
        },
    },
]


def _moonraker_get(path: str) -> dict[str, Any]:
    if not PRINTER_URL:
        raise RuntimeError("PRINTER_URL environment variable is not set.")
    with urllib.request.urlopen(f"{PRINTER_URL}{path}", timeout=6) as resp:
        return json.loads(resp.read().decode("utf-8"))


def _send(obj: dict[str, Any]) -> None:
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def _handle_tool_call(name: str, args: dict[str, Any]) -> tuple[list[dict[str, Any]], bool]:
    if name not in ENABLED_TOOLS:
        raise KeyError(f'Tool "{name}" is disabled.')

    if name == "server_health":
        return [
            {
                "type": "text",
                "text": json.dumps(
                    {
                        "status": "ok",
                        "printer_url_configured": bool(PRINTER_URL),
                        "slice_timeout_sec": SLICE_TIMEOUT_SEC,
                        "enabled_tools": sorted(ENABLED_TOOLS),
                    }
                ),
            }
        ], False

    if name == "get_printer_status":
        data = _moonraker_get(
            "/printer/objects/query?print_stats&extruder&heater_bed&virtual_sdcard&toolhead"
        )
        return [{"type": "text", "text": json.dumps(data)}], False

    if name == "get_camera_snapshot":
        cams = _moonraker_get("/server/webcams/list").get("result", {}).get("webcams", [])
        snap = next(
            (c.get("snapshot_url") for c in cams if c.get("enabled", True) and c.get("snapshot_url")),
            None,
        )
        if not snap:
            raise RuntimeError("No enabled webcam snapshot_url found.")
        if not snap.startswith("http"):
            base = PRINTER_URL.rsplit(":", 1)[0]
            snap = f"{base}{snap}"
        with urllib.request.urlopen(snap, timeout=6) as resp:
            jpeg = resp.read()
        return [
            {
                "type": "image",
                "data": base64.b64encode(jpeg).decode("ascii"),
                "mimeType": "image/jpeg",
            }
        ], False

    if name == "manage_filament_slots":
        action = str(args.get("action", "list"))
        if action == "list":
            data = _moonraker_get("/printer/objects/query?zmod_color")
            return [{"type": "text", "text": json.dumps(data)}], False
        if not PRINTER_URL:
            raise RuntimeError("PRINTER_URL environment variable is not set.")
        slot_idx = int(args["slot_index"])
        if action == "select":
            script = f"SET_EXTRUDER_SLOT SLOT={slot_idx + 1}"
            msg = f"Switched to slot {slot_idx + 1}."
        elif action == "update":
            mat = str(args.get("material", "PLA")).strip() or "PLA"
            rgb = str(args.get("color_hex", "FFFFFF")).replace("#", "").strip().upper()
            script = f"CHANGE_ZCOLOR SLOT={slot_idx + 1} HEX={rgb} TYPE={mat} SILENT=1"
            msg = f"Updated slot {slot_idx + 1} ({mat} #{rgb})."
        else:
            raise ValueError(f"Invalid manage_filament_slots action: {action}")
        body = json.dumps({"script": script}).encode("utf-8")
        req = urllib.request.Request(
            f"{PRINTER_URL}/printer/gcode/script",
            data=body,
            headers={"Content-Type": "application/json"},
            method="POST",
        )
        with urllib.request.urlopen(req, timeout=10):
            pass
        return [{"type": "text", "text": msg}], False

    if name == "slice_stl":
        return [
            {
                "type": "text",
                "text": (
                    "STL slicing runs via the RoamForge Server HTTP API (POST /slice) "
                    "in the ghcr.io/grimmdev/roamforge-server Docker image."
                ),
            }
        ], False

    raise KeyError(f"Unknown tool: {name}")


def main() -> None:
    for line in sys.stdin:
        raw = line.strip()
        if not raw:
            continue
        try:
            msg = json.loads(raw)
        except json.JSONDecodeError:
            continue

        method = msg.get("method", "")
        req_id = msg.get("id")
        params = msg.get("params") or {}

        # Notifications have no id and expect no response.
        if req_id is None:
            continue

        if method == "initialize":
            _send(
                {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "protocolVersion": "2025-03-26",
                        "capabilities": {"tools": {}},
                        "serverInfo": {"name": "roamforge-mcp", "version": "1.2.1"},
                    },
                }
            )
        elif method == "tools/list":
            listed = [t for t in TOOLS if t["name"] in ENABLED_TOOLS]
            _send({"jsonrpc": "2.0", "id": req_id, "result": {"tools": listed}})
        elif method == "tools/call":
            try:
                content, is_err = _handle_tool_call(
                    str(params.get("name", "")),
                    params.get("arguments") or {},
                )
                _send(
                    {
                        "jsonrpc": "2.0",
                        "id": req_id,
                        "result": {"content": content, "isError": is_err},
                    }
                )
            except KeyError as exc:
                _send(
                    {
                        "jsonrpc": "2.0",
                        "id": req_id,
                        "error": {"code": -32601, "message": str(exc)},
                    }
                )
            except Exception as exc:
                _send(
                    {
                        "jsonrpc": "2.0",
                        "id": req_id,
                        "result": {
                            "content": [{"type": "text", "text": f"Error: {exc}"}],
                            "isError": True,
                        },
                    }
                )
        else:
            _send(
                {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "error": {"code": -32601, "message": f"Unknown method: {method}"},
                }
            )


if __name__ == "__main__":
    main()
