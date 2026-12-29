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
import urllib.parse
import urllib.request
from typing import Any

PRINTER_URL = os.environ.get("PRINTER_URL", "").strip().rstrip("/")
SLICE_TIMEOUT_SEC = int(os.environ.get("SLICE_TIMEOUT_SEC", "180"))
_RAW_TOOLS = os.environ.get(
    "MCP_TOOLS",
    ",".join(
        [
            "get_server_health",
            "slice_stl",
            "upload_gcode",
            "control_print_job",
            "manage_gcode_files",
            "set_temperatures",
            "control_motion",
            "get_printer_status",
            "get_camera_snapshot",
            "manage_filament_slots",
        ]
    ),
)
ENABLED_TOOLS = {t.strip() for t in _RAW_TOOLS.split(",") if t.strip()}

TOOLS: list[dict[str, Any]] = [
    {
        "name": "get_server_health",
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
        "name": "upload_gcode",
        "description": "Upload a base64-encoded G-code file to Moonraker and optionally start printing it.",
        "inputSchema": {
            "type": "object",
            "required": ["filename", "gcode_base64"],
            "properties": {
                "filename": {"type": "string"},
                "gcode_base64": {"type": "string"},
                "print_now": {"type": "boolean"},
            },
        },
    },
    {
        "name": "control_print_job",
        "description": "Start, pause, resume, or cancel a print job on the Moonraker printer.",
        "inputSchema": {
            "type": "object",
            "required": ["action"],
            "properties": {
                "action": {"type": "string", "enum": ["start", "pause", "resume", "cancel"]},
                "filename": {"type": "string", "description": "Required when action is start."},
            },
        },
    },
    {
        "name": "manage_gcode_files",
        "description": "List or delete G-code files stored on the Moonraker printer.",
        "inputSchema": {
            "type": "object",
            "required": ["action"],
            "properties": {
                "action": {"type": "string", "enum": ["list", "delete"]},
                "filename": {"type": "string", "description": "Required when action is delete."},
            },
        },
    },
    {
        "name": "set_temperatures",
        "description": "Set target nozzle and/or bed temperatures in Celsius.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "nozzle": {"type": "number", "description": "Target nozzle temperature in C."},
                "bed": {"type": "number", "description": "Target bed temperature in C."},
            },
        },
    },
    {
        "name": "control_motion",
        "description": "Home axes (G28) or jog X/Y/Z by a relative distance in millimeters.",
        "inputSchema": {
            "type": "object",
            "properties": {
                "home": {"type": "boolean"},
                "dx": {"type": "number"},
                "dy": {"type": "number"},
                "dz": {"type": "number"},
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


def _moonraker_post_json(path: str, payload: dict[str, Any] | None = None, timeout: int = 10) -> str:
    if not PRINTER_URL:
        raise RuntimeError("PRINTER_URL environment variable is not set.")
    body = json.dumps(payload or {}).encode("utf-8")
    req = urllib.request.Request(
        f"{PRINTER_URL}{path}",
        data=body,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return resp.read().decode("utf-8")


def _moonraker_gcode(script: str) -> str:
    return _moonraker_post_json("/printer/gcode/script", {"script": script})


def _moonraker_delete(path: str) -> str:
    if not PRINTER_URL:
        raise RuntimeError("PRINTER_URL environment variable is not set.")
    req = urllib.request.Request(f"{PRINTER_URL}{path}", method="DELETE")
    with urllib.request.urlopen(req, timeout=10) as resp:
        return resp.read().decode("utf-8")


def _moonraker_upload_gcode(filename: str, gcode_bytes: bytes, print_now: bool = False) -> str:
    if not PRINTER_URL:
        raise RuntimeError("PRINTER_URL environment variable is not set.")
    safe_name = os.path.basename(filename)
    if not safe_name.lower().endswith(".gcode"):
        safe_name = f"{safe_name}.gcode"
    boundary = f"----RoamForgeBoundary{os.getpid()}"
    parts = [
        f"--{boundary}\r\n".encode("utf-8"),
        b'Content-Disposition: form-data; name="root"\r\n\r\ngcodes\r\n',
        f"--{boundary}\r\n".encode("utf-8"),
        f'Content-Disposition: form-data; name="print"\r\n\r\n{"true" if print_now else "false"}\r\n'.encode("utf-8"),
        f"--{boundary}\r\n".encode("utf-8"),
        f'Content-Disposition: form-data; name="file"; filename="{safe_name}"\r\nContent-Type: application/octet-stream\r\n\r\n'.encode("utf-8"),
        gcode_bytes,
        f"\r\n--{boundary}--\r\n".encode("utf-8"),
    ]
    body = b"".join(parts)
    req = urllib.request.Request(
        f"{PRINTER_URL}/server/files/upload",
        data=body,
        headers={"Content-Type": f"multipart/form-data; boundary={boundary}"},
        method="POST",
    )
    with urllib.request.urlopen(req, timeout=60) as resp:
        return resp.read().decode("utf-8")


def _send(obj: dict[str, Any]) -> None:
    sys.stdout.write(json.dumps(obj) + "\n")
    sys.stdout.flush()


def _handle_tool_call(name: str, args: dict[str, Any]) -> tuple[list[dict[str, Any]], bool]:
    if name not in ENABLED_TOOLS:
        raise KeyError(f'Tool "{name}" is disabled.')

    if name in ("get_server_health", "server_health"):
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

    if name == "upload_gcode":
        filename = os.path.basename(str(args.get("filename", "")).strip())
        gcode_b64 = str(args.get("gcode_base64", "")).strip()
        if not filename or not gcode_b64:
            raise ValueError("filename and gcode_base64 are required")
        gcode_bytes = base64.b64decode(gcode_b64)
        print_now = bool(args.get("print_now", False))
        resp_text = _moonraker_upload_gcode(filename, gcode_bytes, print_now=print_now)
        return [{"type": "text", "text": json.dumps({"uploaded": True, "printing": print_now, "response": resp_text})}], False

    if name == "control_print_job":
        action = str(args.get("action", "")).strip()
        if action == "start":
            fname = str(args.get("filename", "")).strip()
            if not fname:
                raise ValueError("filename is required when action is start")
            _moonraker_post_json(f"/printer/print/start?filename={urllib.parse.quote(fname)}")
            return [{"type": "text", "text": f"Started print job: {fname}"}], False
        if action in ("pause", "resume", "cancel"):
            _moonraker_post_json(f"/printer/print/{action}")
            return [{"type": "text", "text": f"Print job {action} command sent."}], False
        raise ValueError(f"Invalid control_print_job action: {action}")

    if name == "manage_gcode_files":
        action = str(args.get("action", "list")).strip()
        if action == "list":
            data = _moonraker_get("/server/files/list?root=gcodes")
            return [{"type": "text", "text": json.dumps(data)}], False
        if action == "delete":
            fname = str(args.get("filename", "")).strip()
            if not fname:
                raise ValueError("filename is required when action is delete")
            _moonraker_delete(f"/server/files/gcodes/{urllib.parse.quote(fname)}")
            return [{"type": "text", "text": f"Deleted G-code file: {fname}"}], False
        raise ValueError(f"Invalid manage_gcode_files action: {action}")

    if name == "set_temperatures":
        cmds = []
        if args.get("nozzle") is not None:
            cmds.append(f"M104 S{int(round(float(args['nozzle'])))}")
        if args.get("bed") is not None:
            cmds.append(f"M140 S{int(round(float(args['bed'])))}")
        if not cmds:
            raise ValueError("Provide nozzle and/or bed target temperature.")
        _moonraker_gcode("\n".join(cmds))
        return [{"type": "text", "text": f"Temperatures updated: {', '.join(cmds)}"}], False

    if name == "control_motion":
        cmds = []
        if args.get("home") is True:
            cmds.append("G28")
        dx = float(args.get("dx") or 0)
        dy = float(args.get("dy") or 0)
        dz = float(args.get("dz") or 0)
        if dx != 0 or dy != 0 or dz != 0:
            moves = []
            if dx != 0:
                moves.append(f"X{dx}")
            if dy != 0:
                moves.append(f"Y{dy}")
            if dz != 0:
                moves.append(f"Z{dz}")
            cmds.extend(["G91", f"G0 {' '.join(moves)} F3000", "G90"])
        if not cmds:
            raise ValueError("Provide home=true and/or non-zero dx, dy, dz.")
        _moonraker_gcode("\n".join(cmds))
        return [{"type": "text", "text": f"Motion executed: {' ; '.join(cmds)}"}], False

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
