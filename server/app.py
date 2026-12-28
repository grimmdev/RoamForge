"""RoamForge Slice Server — headless OrcaSlicer API for Android & Desktop."""

from __future__ import annotations

import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from fastapi import FastAPI, File, Form, Header, HTTPException, UploadFile
from fastapi.responses import Response

app = FastAPI(title="RoamForge Slice Server", version="1.0.0")

ORCA_BIN = os.environ.get("ORCA_SLICER_BIN", "orca-slicer")
USE_XVFB = os.environ.get("USE_XVFB", "1") == "1"
API_KEY = os.environ.get("ROAMFORGE_API_KEY", "").strip()
SLICE_TIMEOUT_SEC = int(os.environ.get("SLICE_TIMEOUT_SEC", "180"))


def _check_auth(x_api_key: str | None) -> None:
    if API_KEY and x_api_key != API_KEY:
        raise HTTPException(status_code=401, detail="Invalid or missing X-API-Key")


@app.get("/health")
def health() -> dict[str, object]:
    resolved = shutil.which(ORCA_BIN) or (ORCA_BIN if Path(ORCA_BIN).exists() else None)
    return {
        "ok": resolved is not None,
        "slicer_bin": resolved,
        "xvfb": USE_XVFB,
        "auth_enabled": bool(API_KEY),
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
) -> Response:
    _check_auth(x_api_key)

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

        # Optional uniform scale / Z rotation flags if modified from default.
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
