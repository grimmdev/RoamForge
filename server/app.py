"""RoamForge Slice Server — headless OrcaSlicer API + optional MCP endpoint."""

from __future__ import annotations

import base64
import ctypes
import json
import os
import shutil
import socket
import subprocess
import tempfile
import threading
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path
from typing import Any

from fastapi import FastAPI, File, Form, Header, HTTPException, Request, UploadFile
from fastapi.responses import JSONResponse, Response
from fastapi.staticfiles import StaticFiles

app = FastAPI(title="RoamForge Server", version="1.1.0")

ORCA_BIN = os.environ.get("ORCA_SLICER_BIN", "orca-slicer")
NATIVE_SLICER_LIB = os.environ.get(
    "NATIVE_SLICER_LIB",
    "/opt/roamforge_slicer/libroamforge_slicer.so",
)
USE_XVFB = os.environ.get("USE_XVFB", "0") == "1"
API_KEY = os.environ.get("ROAMFORGE_API_KEY", "").strip()
SLICE_TIMEOUT_SEC = int(os.environ.get("SLICE_TIMEOUT_SEC", "180"))
ENABLE_MCP = os.environ.get("ENABLE_MCP", "1") == "1"
PRINTER_URL = os.environ.get("PRINTER_URL", "").strip().rstrip("/")
_NATIVE_LOCK = threading.Lock()
_NATIVE_LIB: ctypes.CDLL | None = None
_NATIVE_LOAD_ERR: str | None = None
_NATIVE_LOADED = False


def _load_native_slicer() -> ctypes.CDLL | None:
    global _NATIVE_LIB, _NATIVE_LOAD_ERR, _NATIVE_LOADED
    if _NATIVE_LOADED:
        return _NATIVE_LIB
    _NATIVE_LOADED = True
    if not NATIVE_SLICER_LIB or not Path(NATIVE_SLICER_LIB).is_file():
        return None
    try:
        lib = ctypes.CDLL(NATIVE_SLICER_LIB)
        lib.rf_slice_stl.argtypes = [
            ctypes.c_char_p,
            ctypes.c_char_p,
            ctypes.POINTER(ctypes.c_char_p),
            ctypes.c_int,
            ctypes.c_double,
            ctypes.c_double,
            ctypes.c_char_p,
            ctypes.c_char_p,
            ctypes.c_int,
        ]
        lib.rf_slice_stl.restype = ctypes.c_int
        lib.rf_slicer_version.argtypes = []
        lib.rf_slicer_version.restype = ctypes.c_char_p
        _NATIVE_LIB = lib
    except Exception as exc:
        _NATIVE_LOAD_ERR = str(exc)
        _NATIVE_LIB = None
    return _NATIVE_LIB


def _plate_dims_from_machine_json(machine_json: str) -> tuple[float, float]:
    try:
        data = json.loads(machine_json)
        area = data.get("printable_area")
        if isinstance(area, list) and area:
            xs: list[float] = []
            ys: list[float] = []
            for pt in area:
                if isinstance(pt, str) and "x" in pt:
                    px, py = pt.split("x", 1)
                    xs.append(float(px))
                    ys.append(float(py))
            if xs and ys:
                return max(xs) - min(xs), max(ys) - min(ys)
    except Exception:
        pass
    return 220.0, 220.0


def _slice_stl_native(
    stl_path: Path,
    out_gcode_path: Path,
    config_paths: list[Path],
    plate_width: float = 220.0,
    plate_depth: float = 220.0,
    resources_dir: str = "",
) -> None:
    lib = _load_native_slicer()
    if lib is None:
        raise RuntimeError(_NATIVE_LOAD_ERR or "Native libslic3r library is not available.")
    cfg_bytes = [str(p).encode("utf-8") for p in config_paths]
    cfg_arr = (ctypes.c_char_p * len(cfg_bytes))(*cfg_bytes)
    err_buf = ctypes.create_string_buffer(2048)
    with _NATIVE_LOCK:
        rc = lib.rf_slice_stl(
            str(stl_path).encode("utf-8"),
            str(out_gcode_path).encode("utf-8"),
            cfg_arr,
            len(cfg_bytes),
            float(plate_width),
            float(plate_depth),
            resources_dir.encode("utf-8"),
            err_buf,
            len(err_buf),
        )
    if rc != 0:
        msg = err_buf.value.decode("utf-8", errors="replace").strip()
        raise RuntimeError(msg or f"rf_slice_stl failed with exit code {rc}")
_RAW_MCP_TOOLS = os.environ.get(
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
MCP_ENABLED_TOOLS = {t.strip() for t in _RAW_MCP_TOOLS.split(",") if t.strip()}


def _check_auth(x_api_key: str | None, authorization: str | None = None) -> None:
    if not API_KEY:
        return
    bearer = ""
    if authorization and authorization.lower().startswith("bearer "):
        bearer = authorization[7:].strip()
    if x_api_key != API_KEY and bearer != API_KEY:
        raise HTTPException(status_code=401, detail="Invalid or missing API key")


@app.get("/health")
def health() -> dict[str, object]:
    native = _load_native_slicer()
    native_ver = None
    if native is not None:
        try:
            raw = native.rf_slicer_version()
            native_ver = raw.decode("utf-8", errors="replace") if raw else None
        except Exception:
            native_ver = "unknown"
    resolved = shutil.which(ORCA_BIN) or (ORCA_BIN if Path(ORCA_BIN).exists() else None)
    return {
        "ok": native is not None or resolved is not None,
        "native_slicer": native is not None,
        "native_slicer_lib": NATIVE_SLICER_LIB if native is not None else None,
        "native_slicer_version": native_ver,
        "native_slicer_error": _NATIVE_LOAD_ERR,
        "slicer_bin": resolved,
        "xvfb": USE_XVFB,
        "auth_enabled": bool(API_KEY),
        "mcp_enabled": ENABLE_MCP,
        "mcp_tools": sorted(MCP_ENABLED_TOOLS),
    }


@app.post("/slice")
async def slice_model(
    file: UploadFile = File(...),
    machine_json: str = Form(...),
    process_json: str = Form(...),
    filament_json: str = Form(...),
    scale: str = Form("1.0"),
    rotation_z_deg: str = Form("0.0"),
    x_api_key: str | None = Header(default=None),
    authorization: str | None = Header(default=None),
) -> Response:
    _check_auth(x_api_key, authorization)

    filename = Path(file.filename or "model.stl").name
    if not filename.lower().endswith((".stl", ".3mf")):
        raise HTTPException(status_code=400, detail="Only .stl and .3mf files are supported.")

    job_dir = Path(tempfile.mkdtemp(prefix="roamforge_"))
    try:
        model_path = job_dir / filename
        model_path.write_bytes(await file.read())

        machine_path = job_dir / "machine.json"
        process_path = job_dir / "process.json"
        filament_path = job_dir / "filament.json"
        out_dir = job_dir / "out"
        out_dir.mkdir(parents=True, exist_ok=True)

        machine_path.write_text(machine_json, encoding="utf-8")
        process_path.write_text(process_json, encoding="utf-8")
        filament_path.write_text(filament_json, encoding="utf-8")

        out_name = f"{Path(filename).stem}_sliced.gcode"
        if filename.lower().endswith(".stl") and _load_native_slicer() is not None:
            pw, pd = _plate_dims_from_machine_json(machine_json)
            gcode_path = out_dir / out_name
            try:
                _slice_stl_native(
                    model_path,
                    gcode_path,
                    [machine_path, process_path, filament_path],
                    plate_width=pw,
                    plate_depth=pd,
                )
            except Exception as exc:
                raise HTTPException(status_code=500, detail=f"Native libslic3r failed: {exc}") from exc
            if not gcode_path.is_file():
                raise HTTPException(status_code=500, detail="Native libslic3r produced no .gcode output.")
            return Response(
                content=gcode_path.read_bytes(),
                media_type="text/plain; charset=utf-8",
                headers={"Content-Disposition": f'attachment; filename="{out_name}"'},
            )

        cmd: list[str] = []
        if USE_XVFB and shutil.which("xvfb-run"):
            cmd.extend(["xvfb-run", "-a"])

        cmd.extend(
            [
                ORCA_BIN,
                "--arrange",
                "1",
                "--slice",
                "1",
                "--outputdir",
                str(out_dir),
                "--load-settings",
                f"{machine_path};{process_path}",
                "--load-filaments",
                str(filament_path),
                "--allow-newer-file",
                str(model_path),
            ]
        )

        try:
            scale_val = float(scale)
            if abs(scale_val - 1.0) > 1e-3:
                cmd.insert(-1, f"--scale={scale_val:.4f}")
        except ValueError:
            pass

        try:
            rot_val = float(rotation_z_deg)
            if abs(rot_val) > 0.1:
                cmd.insert(-1, f"--rotate={rot_val:.2f}")
        except ValueError:
            pass

        proc = subprocess.run(
            cmd,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            text=True,
            timeout=SLICE_TIMEOUT_SEC,
            check=False,
        )
        if proc.returncode != 0:
            detail = (proc.stderr or proc.stdout or f"exit code {proc.returncode}").strip()
            raise HTTPException(status_code=500, detail=f"OrcaSlicer failed: {detail[-2000:]}")

        gcode_files = list(out_dir.rglob("*.gcode"))
        if not gcode_files:
            raise HTTPException(status_code=500, detail="OrcaSlicer produced no .gcode output.")

        gcode_path = gcode_files[0]
        gcode_bytes = gcode_path.read_bytes()
        out_name = f"{Path(filename).stem}_sliced.gcode"
        return Response(
            content=gcode_bytes,
            media_type="text/plain; charset=utf-8",
            headers={"Content-Disposition": f'attachment; filename="{out_name}"'},
        )
    except subprocess.TimeoutExpired as exc:
        raise HTTPException(status_code=504, detail="Slicing timed out.") from exc
    finally:
        shutil.rmtree(job_dir, ignore_errors=True)


_MCP_TOOL_DEFS: list[dict[str, Any]] = [
    {
        "name": "get_server_health",
        "description": "Check slice server status and available OrcaSlicer binary.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "get_printer_status",
        "description": "Query Moonraker printer status via PRINTER_URL.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "get_camera_snapshot",
        "description": "Capture a JPEG snapshot from the configured Moonraker webcam.",
        "inputSchema": {"type": "object", "properties": {}},
    },
    {
        "name": "slice_stl",
        "description": "Slice a base64-encoded STL/3MF model with OrcaSlicer and optionally upload or start printing it.",
        "inputSchema": {
            "type": "object",
            "required": ["stl_base64", "filename"],
            "properties": {
                "stl_base64": {"type": "string"},
                "filename": {"type": "string"},
                "output_filename": {"type": "string", "description": "Optional output .gcode filename."},
                "layer_height": {"type": "number"},
                "infill_percent": {"type": "integer"},
                "enable_supports": {"type": "boolean"},
                "brim_type": {"type": "string"},
                "include_gcode": {"type": "boolean"},
                "upload": {"type": "boolean", "description": "Upload resulting G-code to Moonraker."},
                "print_now": {"type": "boolean", "description": "Start printing immediately after upload."},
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
        "name": "send_gcode",
        "description": "Send raw G-code or Klipper macros to Moonraker.",
        "inputSchema": {
            "type": "object",
            "required": ["script"],
            "properties": {"script": {"type": "string"}},
        },
    },
]


def _moonraker_get(path: str) -> dict[str, Any]:
    if not PRINTER_URL:
        raise RuntimeError("PRINTER_URL is not configured on this server.")
    with urllib.request.urlopen(f"{PRINTER_URL}{path}", timeout=6) as resp:
        return json.loads(resp.read().decode("utf-8"))


def _moonraker_post_json(path: str, payload: dict[str, Any] | None = None, timeout: int = 10) -> str:
    if not PRINTER_URL:
        raise RuntimeError("PRINTER_URL is not configured on this server.")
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
        raise RuntimeError("PRINTER_URL is not configured on this server.")
    req = urllib.request.Request(f"{PRINTER_URL}{path}", method="DELETE")
    with urllib.request.urlopen(req, timeout=10) as resp:
        return resp.read().decode("utf-8")


def _moonraker_upload_gcode(filename: str, gcode_bytes: bytes, print_now: bool = False) -> str:
    if not PRINTER_URL:
        raise RuntimeError("PRINTER_URL is not configured on this server.")
    safe_name = Path(filename).name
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


@app.post("/mcp")
async def mcp_endpoint(
    request: Request,
    x_api_key: str | None = Header(default=None),
    authorization: str | None = Header(default=None),
) -> Response:
    if not ENABLE_MCP:
        raise HTTPException(status_code=404, detail="MCP server is disabled (ENABLE_MCP=0).")
    _check_auth(x_api_key, authorization)

    msg = await request.json()
    req_id = msg.get("id")
    method = msg.get("method", "")
    params = msg.get("params") or {}

    if method == "notifications/initialized":
        return Response(status_code=202)

    if method == "initialize":
        return JSONResponse(
            {
                "jsonrpc": "2.0",
                "id": req_id,
                "result": {
                    "protocolVersion": "2025-03-26",
                    "capabilities": {"tools": {}},
                    "serverInfo": {"name": "roamforge-slice-server-mcp", "version": "1.1.0"},
                },
            }
        )

    if method == "tools/list":
        tools = [t for t in _MCP_TOOL_DEFS if t["name"] in MCP_ENABLED_TOOLS]
        return JSONResponse({"jsonrpc": "2.0", "id": req_id, "result": {"tools": tools}})

    if method == "tools/call":
        name = params.get("name", "")
        args = params.get("arguments") or {}
        if name not in MCP_ENABLED_TOOLS:
            return JSONResponse(
                {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "error": {"code": -32601, "message": f'Tool "{name}" is disabled.'},
                }
            )
        try:
            if name in ("get_server_health", "server_health"):
                content = [{"type": "text", "text": json.dumps(health())}]
            elif name == "get_printer_status":
                data = _moonraker_get(
                    "/printer/objects/query?print_stats&extruder&heater_bed&virtual_sdcard&toolhead"
                )
                content = [{"type": "text", "text": json.dumps(data)}]
            elif name == "get_camera_snapshot":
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
                content = [
                    {
                        "type": "image",
                        "data": base64.b64encode(jpeg).decode("ascii"),
                        "mimeType": "image/jpeg",
                    }
                ]
            elif name == "slice_stl":
                stl_b64 = str(args.get("stl_base64", "")).strip()
                filename = Path(str(args.get("filename", "model.stl"))).name
                if not stl_b64:
                    raise ValueError("stl_base64 is required")
                lh = float(args.get("layer_height", 0.20))
                infill = int(args.get("infill_percent", 15))
                supports = "1" if args.get("enable_supports", False) else "0"
                brim = str(args.get("brim_type", "no_brim"))
                machine_cfg = {
                    "type": "machine",
                    "from": "system",
                    "name": "RoamForge Machine",
                    "printer_settings_id": "RoamForge Machine",
                    "gcode_flavor": "klipper",
                    "use_relative_e_distances": "1",
                    "layer_change_gcode": ";LAYER_CHANGE\nG92 E0",
                    "printable_area": ["0x0", "220x0", "220x220", "0x220"],
                    "printable_height": "220",
                    "nozzle_diameter": ["0.4"],
                }
                process_cfg = {
                    "type": "process",
                    "from": "system",
                    "name": "RoamForge Process",
                    "print_settings_id": "RoamForge Process",
                    "compatible_printers": ["RoamForge Machine"],
                    "layer_height": f"{lh:.2f}",
                    "initial_layer_print_height": f"{lh:.2f}",
                    "sparse_infill_density": f"{infill}%",
                    "enable_support": supports,
                    "brim_type": brim,
                }
                filament_cfg = {
                    "type": "filament",
                    "from": "system",
                    "name": "RoamForge Filament",
                    "filament_settings_id": ["RoamForge Filament"],
                    "compatible_printers": ["RoamForge Machine"],
                }
                job_dir = Path(tempfile.mkdtemp(prefix="roamforge_mcp_"))
                try:
                    model_path = job_dir / filename
                    model_path.write_bytes(base64.b64decode(stl_b64))
                    (job_dir / "machine.json").write_text(json.dumps(machine_cfg), encoding="utf-8")
                    (job_dir / "process.json").write_text(json.dumps(process_cfg), encoding="utf-8")
                    (job_dir / "filament.json").write_text(json.dumps(filament_cfg), encoding="utf-8")
                    out_dir = job_dir / "out"
                    out_dir.mkdir(parents=True, exist_ok=True)
                    requested_out = str(args.get("output_filename", "")).strip()
                    if requested_out:
                        out_name = Path(requested_out).name
                        if not out_name.lower().endswith(".gcode"):
                            out_name = f"{out_name}.gcode"
                    else:
                        out_name = f"{Path(filename).stem}_sliced.gcode"
                    if filename.lower().endswith(".stl") and _load_native_slicer() is not None:
                        gcode_path = out_dir / out_name
                        _slice_stl_native(
                            model_path,
                            gcode_path,
                            [job_dir / "machine.json", job_dir / "process.json", job_dir / "filament.json"],
                            plate_width=220.0,
                            plate_depth=220.0,
                        )
                        gcode_bytes = gcode_path.read_bytes()
                    else:
                        cmd = ["xvfb-run", "-a"] if USE_XVFB and shutil.which("xvfb-run") else []
                        cmd.extend([
                            ORCA_BIN, "--arrange", "1", "--slice", "1",
                            "--outputdir", str(out_dir),
                            "--load-settings", f"{job_dir / 'machine.json'};{job_dir / 'process.json'}",
                            "--load-filaments", str(job_dir / "filament.json"),
                            "--allow-newer-file", str(model_path),
                        ])
                        proc = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, timeout=SLICE_TIMEOUT_SEC, check=False)
                        if proc.returncode != 0:
                            raise RuntimeError((proc.stderr or proc.stdout or f"exit {proc.returncode}")[-1500:])
                        gcode_files = list(out_dir.rglob("*.gcode"))
                        if not gcode_files:
                            raise RuntimeError("No .gcode output generated")
                        gcode_bytes = gcode_files[0].read_bytes()
                    should_upload = bool(args.get("upload", False) or args.get("print_now", False))
                    if should_upload:
                        _moonraker_upload_gcode(out_name, gcode_bytes, print_now=bool(args.get("print_now", False)))
                    payload: dict[str, Any] = {
                        "gcode_filename": out_name,
                        "size_bytes": len(gcode_bytes),
                        "uploaded": should_upload,
                        "printing": bool(args.get("print_now", False)),
                    }
                    if args.get("include_gcode", False):
                        payload["gcode_base64"] = base64.b64encode(gcode_bytes).decode("ascii")
                    content = [{"type": "text", "text": json.dumps(payload)}]
                finally:
                    shutil.rmtree(job_dir, ignore_errors=True)
            elif name == "upload_gcode":
                filename = Path(str(args.get("filename", "")).strip()).name
                gcode_b64 = str(args.get("gcode_base64", "")).strip()
                if not filename or not gcode_b64:
                    raise ValueError("filename and gcode_base64 are required")
                gcode_bytes = base64.b64decode(gcode_b64)
                print_now = bool(args.get("print_now", False))
                resp_text = _moonraker_upload_gcode(filename, gcode_bytes, print_now=print_now)
                content = [{"type": "text", "text": json.dumps({"uploaded": True, "printing": print_now, "response": resp_text})}]
            elif name == "control_print_job":
                action = str(args.get("action", "")).strip()
                if action == "start":
                    fname = str(args.get("filename", "")).strip()
                    if not fname:
                        raise ValueError("filename is required when action is start")
                    _moonraker_post_json(f"/printer/print/start?filename={urllib.parse.quote(fname)}")
                    content = [{"type": "text", "text": f"Started print job: {fname}"}]
                elif action in ("pause", "resume", "cancel"):
                    _moonraker_post_json(f"/printer/print/{action}")
                    content = [{"type": "text", "text": f"Print job {action} command sent."}]
                else:
                    raise ValueError(f"Invalid control_print_job action: {action}")
            elif name == "manage_gcode_files":
                action = str(args.get("action", "list")).strip()
                if action == "list":
                    data = _moonraker_get("/server/files/list?root=gcodes")
                    content = [{"type": "text", "text": json.dumps(data)}]
                elif action == "delete":
                    fname = str(args.get("filename", "")).strip()
                    if not fname:
                        raise ValueError("filename is required when action is delete")
                    _moonraker_delete(f"/server/files/gcodes/{urllib.parse.quote(fname)}")
                    content = [{"type": "text", "text": f"Deleted G-code file: {fname}"}]
                else:
                    raise ValueError(f"Invalid manage_gcode_files action: {action}")
            elif name == "set_temperatures":
                cmds = []
                if args.get("nozzle") is not None:
                    cmds.append(f"M104 S{int(round(float(args['nozzle'])))}")
                if args.get("bed") is not None:
                    cmds.append(f"M140 S{int(round(float(args['bed'])))}")
                if not cmds:
                    raise ValueError("Provide nozzle and/or bed target temperature.")
                _moonraker_gcode("\n".join(cmds))
                content = [{"type": "text", "text": f"Temperatures updated: {', '.join(cmds)}"}]
            elif name == "control_motion":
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
                content = [{"type": "text", "text": f"Motion executed: {' ; '.join(cmds)}"}]
            elif name == "manage_filament_slots":
                action = str(args.get("action", "list"))
                if action == "list":
                    data = _moonraker_get("/printer/objects/query?zmod_color")
                    content = [{"type": "text", "text": json.dumps(data)}]
                elif action == "select":
                    slot_idx = int(args["slot_index"])
                    script = f"SET_EXTRUDER_SLOT SLOT={slot_idx + 1}"
                    body = json.dumps({"script": script}).encode("utf-8")
                    req = urllib.request.Request(
                        f"{PRINTER_URL}/printer/gcode/script",
                        data=body,
                        headers={"Content-Type": "application/json"},
                        method="POST",
                    )
                    with urllib.request.urlopen(req, timeout=10):
                        pass
                    content = [{"type": "text", "text": f"Switched to slot {slot_idx + 1}."}]
                elif action == "update":
                    slot_idx = int(args["slot_index"])
                    mat = str(args.get("material", "PLA")).strip() or "PLA"
                    rgb = str(args.get("color_hex", "FFFFFF")).replace("#", "").strip().upper()
                    script = f"CHANGE_ZCOLOR SLOT={slot_idx + 1} HEX={rgb} TYPE={mat} SILENT=1"
                    body = json.dumps({"script": script}).encode("utf-8")
                    req = urllib.request.Request(
                        f"{PRINTER_URL}/printer/gcode/script",
                        data=body,
                        headers={"Content-Type": "application/json"},
                        method="POST",
                    )
                    with urllib.request.urlopen(req, timeout=10):
                        pass
                    content = [{"type": "text", "text": f"Updated slot {slot_idx + 1} ({mat} #{rgb})."}]
                else:
                    raise ValueError(f"Invalid manage_filament_slots action: {action}")
            elif name == "send_gcode":
                script = str(args.get("script", "")).strip()
                if not script:
                    raise ValueError("script is required")
                body = json.dumps({"script": script}).encode("utf-8")
                req = urllib.request.Request(
                    f"{PRINTER_URL}/printer/gcode/script",
                    data=body,
                    headers={"Content-Type": "application/json"},
                    method="POST",
                )
                with urllib.request.urlopen(req, timeout=10) as resp:
                    content = [{"type": "text", "text": resp.read().decode("utf-8")}]
            else:
                raise ValueError(f"Unknown tool: {name}")
            return JSONResponse(
                {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {"content": content, "isError": False},
                }
            )
        except Exception as exc:
            return JSONResponse(
                {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "content": [{"type": "text", "text": f"Error: {exc}"}],
                        "isError": True,
                    },
                }
            )

    return JSONResponse(
        {
            "jsonrpc": "2.0",
            "id": req_id,
            "error": {"code": -32601, "message": f"Unknown method: {method}"},
        }
    )


def _validate_printer_host(host: str, port: int) -> tuple[str, int]:
    clean_host = (host or "").strip()
    if not clean_host or any(c in clean_host for c in " \t\r\n/@?\\"):
        raise HTTPException(status_code=400, detail="Invalid printer host")
    if port < 1 or port > 65535:
        raise HTTPException(status_code=400, detail="Invalid printer port")
    return clean_host, port


@app.post("/proxy/flashforge/http")
async def proxy_flashforge_http(
    request: Request,
    x_api_key: str | None = Header(default=None),
    authorization: str | None = Header(default=None),
) -> Response:
    _check_auth(x_api_key, authorization)
    payload = await request.json()
    host, port = _validate_printer_host(
        str(payload.get("host", "")),
        int(payload.get("port", 8898)),
    )
    path = str(payload.get("path", "/detail")).strip()
    if not path.startswith("/") or "://" in path or ".." in path:
        raise HTTPException(status_code=400, detail="Invalid printer API path")
    body = payload.get("body") or {}
    target_url = f"http://{host}:{port}{path}"
    data = json.dumps(body).encode("utf-8")
    req = urllib.request.Request(
        target_url,
        data=data,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=6) as resp:
            raw = resp.read()
            media_type = resp.headers.get("Content-Type", "application/json")
            return Response(content=raw, status_code=resp.status, media_type=media_type)
    except urllib.error.HTTPError as exc:
        raw = exc.read()
        return Response(content=raw, status_code=exc.code, media_type="application/json")
    except Exception as exc:
        return JSONResponse({"error": str(exc)}, status_code=502)


@app.post("/proxy/flashforge/tcp")
async def proxy_flashforge_tcp(
    request: Request,
    x_api_key: str | None = Header(default=None),
    authorization: str | None = Header(default=None),
) -> JSONResponse:
    _check_auth(x_api_key, authorization)
    payload = await request.json()
    host, port = _validate_printer_host(
        str(payload.get("host", "")),
        int(payload.get("port", 8899)),
    )
    command = str(payload.get("command", "")).strip()
    if not command:
        raise HTTPException(status_code=400, detail="Command is required")
    line = (command + "\r\n").encode("utf-8")
    try:
        with socket.create_connection((host, port), timeout=5) as sock:
            sock.settimeout(5)
            sock.sendall(line)
            chunks: list[bytes] = []
            while True:
                try:
                    data = sock.recv(4096)
                except socket.timeout:
                    break
                if not data:
                    break
                chunks.append(data)
                if b"ok" in data.lower():
                    break
            return JSONResponse({"response": b"".join(chunks).decode("utf-8", errors="replace").strip()})
    except Exception as exc:
        return JSONResponse({"error": str(exc)}, status_code=502)


@app.post("/proxy/flashforge/upload")
async def proxy_flashforge_upload(
    file: UploadFile = File(...),
    host: str = Form(...),
    port: int = Form(8898),
    serial_number: str = Form(""),
    check_code: str = Form(""),
    print_now: str = Form("false"),
    x_api_key: str | None = Header(default=None),
    authorization: str | None = Header(default=None),
) -> Response:
    _check_auth(x_api_key, authorization)
    clean_host, clean_port = _validate_printer_host(host, port)
    file_bytes = await file.read()
    filename = file.filename or "print.gcode"
    boundary = f"----RoamForgeBoundary{os.urandom(8).hex()}"
    body = (
        f"--{boundary}\r\n"
        f'Content-Disposition: form-data; name="gcodeFile"; filename="{filename}"\r\n'
        f"Content-Type: application/octet-stream\r\n\r\n"
    ).encode("utf-8") + file_bytes + f"\r\n--{boundary}--\r\n".encode("utf-8")
    req = urllib.request.Request(
        f"http://{clean_host}:{clean_port}/uploadGcode",
        data=body,
        headers={
            "Content-Type": f"multipart/form-data; boundary={boundary}",
            "serialNumber": serial_number,
            "checkCode": check_code,
            "printNow": print_now,
        },
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            return Response(content=resp.read(), status_code=resp.status)
    except urllib.error.HTTPError as exc:
        return Response(content=exc.read(), status_code=exc.code)
    except Exception as exc:
        return JSONResponse({"error": str(exc)}, status_code=502)


_STATIC_DIR = Path(__file__).parent / "static"
if _STATIC_DIR.is_dir() and (_STATIC_DIR / "index.html").is_file():
    app.mount("/", StaticFiles(directory=str(_STATIC_DIR), html=True), name="web")
