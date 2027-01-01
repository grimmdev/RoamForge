# RoamForge Server

Self-hosted container that bundles the full RoamForge web UI, a headless OrcaSlicer backend (`POST /slice`), and an optional MCP endpoint (`POST /mcp`).

## Quick Start with Docker Compose

Save this as `docker-compose.yml` and run `docker compose up -d`:

```yaml
services:
  roamforge-server:
    image: ghcr.io/grimmdev/roamforge-server:latest
    container_name: roamforge-server
    restart: unless-stopped
    ports:
      - "8088:8088"
    environment:
      - USE_XVFB=1
      - SLICE_TIMEOUT_SEC=180
      - ENABLE_MCP=1
      # Optional: require an API key for /slice and /mcp (X-API-Key or Bearer token)
      # - ROAMFORGE_API_KEY=change-me
      # Optional: Moonraker URL for MCP printer status and camera snapshots
      # - PRINTER_URL=http://192.168.1.50:7125
      # Optional: comma-separated list of enabled MCP tools
      # - MCP_TOOLS=get_server_health,slice_stl,get_printer_status,get_camera_snapshot
```

Open `http://<server-ip>:8088` in your browser for the full web UI, or check the API status with:

```bash
curl http://localhost:8088/health
```

## Quick Start with `docker run`

```bash
docker run -d \
  --name roamforge-server \
  --restart unless-stopped \
  -p 8088:8088 \
  -e SLICE_TIMEOUT_SEC=180 \
  ghcr.io/grimmdev/roamforge-server:latest
```

## Environment Variables

| Variable | Default | Description |
| --- | --- | --- |
| `USE_XVFB` | `1` | Runs OrcaSlicer under a virtual framebuffer (`1` on, `0` off). Keep `1` in headless containers. |
| `SLICE_TIMEOUT_SEC` | `180` | Max seconds allowed per slice job before aborting. |
| `ROAMFORGE_API_KEY` | *(empty)* | When set, `/slice` and `/mcp` require this key via `X-API-Key` or `Authorization: Bearer <key>`. |
| `ENABLE_MCP` | `1` | Enables the `POST /mcp` JSON-RPC endpoint (`1` on, `0` off). |
| `PRINTER_URL` | *(empty)* | Moonraker base URL (for example `http://192.168.1.50:7125`) used by MCP printer status and camera tools. |
| `MCP_TOOLS` | `get_server_health,slice_stl,get_printer_status,get_camera_snapshot` | Comma-separated allowlist of MCP tools exposed by `/mcp`. |
| `ORCA_SLICER_BIN` | `/opt/orcaslicer/AppRun` | Path to the OrcaSlicer executable inside the container. |

## Connect Desktop or Mobile Apps

1. Open RoamForge and go to **Slice > Plate > Slice Settings > Machine & Profile**.
2. Set **Remote Slicer Worker URL** to `http://<server-ip>:8088` (or your HTTPS reverse proxy URL).
3. Import an `.stl` file, adjust settings if needed, and click **Slice Model**.

When using the built-in web UI at `http://<server-ip>:8088`, it automatically points slicing requests to the same server origin.

## Headless MCP-Only Image

For MCP clients without the Flutter web UI, use `ghcr.io/grimmdev/roamforge-mcp:latest` (built from `Dockerfile.mcp` with the Rust server):

```bash
# stdio transport (default) for Claude Desktop, Cursor, and other MCP hosts
docker run -i --rm \
  -e PRINTER_HOST=192.168.1.50 \
  -e PRINTER_URL=http://192.168.1.50:7125 \
  ghcr.io/grimmdev/roamforge-mcp:latest

# HTTP JSON-RPC transport (POST /mcp) on port 8787
docker compose --profile mcp up -d roamforge-mcp
```

## Endpoints

- `GET /` serves the full RoamForge web UI (when built into `server/static`).
- `GET /health` returns slicer binary status and whether API key auth is enabled.
- `POST /slice` (`multipart/form-data`) accepts `file`, `machine_json`, `process_json`, `filament_json`, optional `scale`, and optional `rotation_z_deg`, and returns `.gcode`.
- `GET /state` and `PUT /state` read and write the server-side `AppDataStore` (presets, scripts, spools, history, printer configs) encrypted at rest with hybrid post-quantum encryption (`X25519 + ML-KEM-768 + HKDF-SHA256 + AES-256-GCM`). Requires `ROAMFORGE_API_KEY` when set.
- `POST /mcp` serves the MCP HTTP JSON-RPC 2.0 endpoint.
