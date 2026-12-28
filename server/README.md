# RoamForge Slice Server

Lightweight headless **OrcaSlicer** HTTP API (`POST /slice`, `GET /health`) so **RoamForge** on **Android, Windows, and Linux** all get exact, print-safe OrcaSlicer G-code (walls, gyroid/cubic infill, tree supports, brim, temps, speeds) with zero on-device bloat.

## Quick Start (Docker)

```bash
cd server
docker compose up -d --build
```

Verify it’s running:

```bash
curl http://localhost:8088/health
```

## Connect RoamForge

1. Open **RoamForge → Slice → Settings**.
2. Set **Remote Slicer Worker URL** to:
   * Local PC / LAN: `http://<server-ip>:8088`
   * Hosted server: `https://slice.yourdomain.com`
3. Go to **Slice → Plate**, import an `.stl` or `.3mf`, and tap **Slice Model**.

## API

* `GET /health` — returns slicer binary status and whether auth is enabled.
* `POST /slice` (`multipart/form-data`):
  * `file` — `.stl` or `.3mf` model
  * `machine_json` — OrcaSlicer machine profile JSON
  * `process_json` — OrcaSlicer process profile JSON
  * `filament_json` — OrcaSlicer filament profile JSON
  * `scale` *(optional)* — uniform scale multiplier (default `1.0`)
  * `rotation_z_deg` *(optional)* — Z rotation in degrees (default `0.0`)
  * Returns the sliced `.gcode` file (`text/plain`).
