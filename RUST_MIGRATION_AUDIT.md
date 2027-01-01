# RoamForge Rust Migration Audit

Generated: 2026-12-31
Scope: Exact comparison of retired Python `server/` (`HEAD:server/app.py`, `HEAD:server/mcp_stdio.py`) and existing Dart `lib/` modules against the new Rust crates (`native/roamforge_core`, `native/roamforge_server`, `native/roamforge_renderer`).

---

## 1. What Is Already Implemented in Rust

| Crate | Path | Targets Verified | Size / Notes |
| --- | --- | --- | --- |
| `roamforge_renderer` | `native/roamforge_renderer/` | Windows, Android, Linux, macOS | `wgpu` 3D STL and G-code renderer (`5.04 MB` DLL) |
| `roamforge_core` | `native/roamforge_core/` | Windows DLL, Android `arm64-v8a` `.so`, `wasm32-unknown-unknown` | `259.5 KB` DLL, `604.7 KB` `.so`, 5/5 unit tests passing |
| `roamforge_server` | `native/roamforge_server/` | Windows release `.exe`, multi-stage `Dockerfile` | `axum` + `tokio` + `reqwest`/`rustls`, 2/2 unit tests passing, live HTTP + `--stdio` MCP + mock camera snapshot tested |

### C-ABI Exports in `roamforge_core`
- `rf_core_version`
- `rf_core_free_string`
- `rf_core_inspect_stl_json`
- `rf_core_analyze_gcode_json`
- `rf_core_mcp_tools_json`
- `rf_core_ff_parse_m105_json`
- `rf_core_ff_parse_m27_progress`

### Modules in `roamforge_core`
- `models.rs`: `PrinterKind`, `PrinterStatus`, `PrinterConfig`, `TempReading`, `FilamentSlot`, `PrinterTelemetry`, `RemoteGcodeFile`, `ConsoleEntry`, `PrinterCapabilities`
- `stl.rs`: Binary and ASCII STL summary parser (`triangle_count`, `min`, `max`, `size`, `center`, `volume_cm3`, `surface_area_cm2`)
- `gcode.rs`: G-code header and move analyzer (`layer_count`, `max_z_mm`, `extrude_moves`, `travel_moves`, `filament_mm`, `filament_grams`, `estimated_time_seconds`, `generator`)
- `slicer.rs`: `SliceJobOptions` with `to_machine_profile_json`, `to_process_profile_json`, `to_filament_profile_json`, plus `SlicerEngine` trait
- `driver.rs`: `flashforge_tcp` command builders and `M105`/`M27` parsers; `moonraker` endpoint and G-code script helpers
- `mcp.rs`: Canonical 9-tool registry and JSON schemas

---

## 2. Python Server Parity (`HEAD:server/app.py` and `HEAD:server/mcp_stdio.py`)

All Python routes, env vars (with legacy aliases), auth middleware, slicer timeout/Xvfb support, and MCP tool handlers are now ported into `native/roamforge_server/src/main.rs`.

| Item | Status in Rust |
| --- | --- |
| `GET /health`, `POST /slice`, `POST /mcp`, `POST /proxy/flashforge/{http,tcp,upload}` | Implemented |
| `GET /mcp/tools`, `POST /inspect/stl`, `POST /inspect/gcode`, `POST /profiles/orca` | Added in Rust |
| `ROAMFORGE_API_KEY` (`X-API-Key` / `Authorization: Bearer`) | Implemented (`check_auth`) |
| `ENABLE_MCP`, `MCP_TOOLS` allowlist | Implemented |
| `ORCA_SLICER_BIN` / `ORCA_CLI_PATH`, `PRINTER_URL` / `MOONRAKER_URL` | Implemented (both names accepted) |
| `SLICE_TIMEOUT_SEC`, `USE_XVFB` (`xvfb-run -a`) | Implemented in `run_orca_slice` |
| All 11 MCP tools (`get_printer_status`, `get_camera_snapshot`, `set_temperatures`, `control_print_job` incl. `start`, `control_motion` incl. FlashForge `jog`, `send_gcode`, `emergency_stop`, `slice_stl`, `upload_gcode`, `manage_gcode_files`, `manage_filament_slots`) | Implemented |
| Direct `libloading` FFI loading of `libroamforge_slicer.so` / `roamforge_slicer.dll` (`NATIVE_SLICER_LIB` / `NATIVE_SLIC3R_LIB`) | Implemented (`try_native_slice_ffi`), falls back to CLI subprocess `ORCA_SLICER_BIN` / `ORCA_CLI_PATH` |
| Hybrid PQ encrypted local store (`AppDataStore` + `X25519+ML-KEM-768+HKDF-SHA256+AES-256-GCM`) | Implemented (`STATE_FILE` / `STATE_KEY_FILE`) |
| Live Printables GraphQL search in `search_market_models` | Implemented (with fallback catalog search URLs) |
| Android local ABIs built | `arm64-v8a` and `x86_64` in `android/app/src/main/jniLibs/` (`armeabi-v7a` built in CI `release.yml`) |

---

## 3. Dart App Parity (`lib/`)

### Wired to `roamforge_core` via FFI
- `lib/core/security/hybrid_encrypted_store_io.dart`: Switched writes to constant-time RustCrypto `roamforge_core::crypto` (`X25519+ML-KEM-768+HKDF-SHA256+AES-256-GCM`, envelope `v: 2`) while keeping backwards-read compatibility for legacy `v: 1` entries.
- `lib/slicer/slicer_service.dart`: `toMachineProfileJson`, `toProcessProfileJson`, `toFilamentProfileJson` delegate to `RoamForgeCoreBridge.buildOrcaProfiles` on native targets.
- `lib/slicer/stl_parser.dart`: `StlParser.parseMetadata` calls `RoamForgeCoreBridge.inspectStl` on native targets (pure-Dart fallback on web and ASCII when unavailable).
- `lib/slicer/gcode_parser.dart`: `GcodeParser.parse` calls `RoamForgeCoreBridge.analyzeGcode` for filament mm, grams, and estimated time (pure-Dart fallback on web).
- `lib/drivers/flashforge_lan_driver.dart`: `_pollTcp` calls `RoamForgeCoreBridge.parseFlashForgeM105` (regex fallback on web).

### Still Only in Dart
- **Core / state:** `app_state.dart`, `app_updater.dart`, `dependency_manager_io.dart`
- **Drivers:** Full async socket/HTTP/polling implementations in `flashforge_lan_driver.dart`, `moonraker_driver.dart`, and `tcp_client_io.dart` (only `M105`/`M27` parsing and command builders are in Rust)
- **Parsers:** Full triangle-by-triangle mesh parsing in `stl_parser.dart` and segment-by-segment layer geometry in `gcode_parser.dart`
- **Slicers:** `local_slicer_io.dart`, `native_slicer_io.dart`, `android_proot_slicer.dart`, `slicer_service.dart` (profile builders are duplicated in Dart and Rust)
- **Built-in Dart MCP server (`lib/mcp/mcp_server_io.dart`):** 17 tools total. Tools in Dart MCP that are NOT yet in `roamforge_core::mcp_tools()`:
  - `home_and_jog` (Rust uses `control_motion`)
  - `print_control` (Rust uses `control_print_job`)
  - `list_and_manage_files` (Rust uses `manage_gcode_files`)
  - `manage_temp_presets`
  - `manage_gcode_scripts`
  - `send_gcode`
  - `manage_spools`
  - `get_print_history`
  - `get_temp_history`
  - `search_market_models`
  - `download_market_model`
  - `emergency_stop`

---

## 4. WebAssembly Slicer and Offline PWA Status

- **Done:**
  - `flutter build web --release --wasm` succeeds (`build/web/main.dart.wasm`, `2.69 MB`, plus `main.dart.js`, `3.21 MB` fallback).
  - OrcaSlicer `libslic3r` compiled locally to single-threaded `engine-st.wasm` (`10.57 MB` raw / `2.24 MB` brotli) and staged in `web/engine/` with AGPL-3.0 `NOTICE.md`.
  - Custom offline Service Worker (`web/rf_sw.js`) registered in `web/index.html`.
  - Web slicer bridge (`web/slicer_worker_bridge.js` + `lib/slicer/local_slicer_web.dart`) wired into `lib/slicer/local_slicer.dart`.
- **Remaining:**
  - Verify live offline reload and in-browser `.stl` slice inside Chromium with network disabled.
  - Decide whether `web/engine/` binaries are committed directly or pulled from a separate AGPL-3.0 release artifact during CI.

---

## 5. Prioritized Remaining Gaps

1. **Close Python parity in `roamforge_server`:**
   - Add `ROAMFORGE_API_KEY` (`X-API-Key` / `Authorization: Bearer`) middleware.
   - Add `ENABLE_MCP` and `MCP_TOOLS` allowlist env vars, and accept `ORCA_SLICER_BIN` + `PRINTER_URL` aliases alongside `ORCA_CLI_PATH` + `MOONRAKER_URL`.
   - Add `SLICE_TIMEOUT_SEC` timeout and optional `USE_XVFB` wrapper to `POST /slice`.
   - Implement direct FFI loading of `libroamforge_slicer.so` / `roamforge_slicer.dll` behind `SlicerEngine` (or confirm CLI-only in Docker).
   - Port missing MCP tool handlers: `send_gcode`, `emergency_stop`, `upload_gcode`, `manage_gcode_files`, `manage_filament_slots`, `slice_stl`, `control_print_job` (`start`), and FlashForge relative `control_motion` (`jog`).
2. **Test `roamforge_server` Docker image:** Build `native/roamforge_server/Dockerfile` once the Docker daemon is running.
3. **Update `server/README.md` and `server/docker-compose.yml`:** Align env var names and docs with the Rust server.
4. **Device smoke tests:** Test Windows release binary (`roamforge.exe`) and Android `arm64-v8a` release-signed APK against a real printer.
