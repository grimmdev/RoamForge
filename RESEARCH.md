# RoamForge — FlashForge Firmware, Protocol & Flutter Architecture Research

*Compiled: 2026-12-27*

---

## 1. Executive Summary

- **Does FlashForge run Klipper by default?** **Yes.** Out of the box, the FlashForge Adventurer 5M, 5M Pro, and **AD5X** run a **closed-source, heavily modified fork of Klipper** on an Allwinner T113-S3 processor. However, FlashForge locks down the OS—there is no standard SSH access and no exposed **Moonraker**, **Fluidd**, or **Mainsail** API.
- **What does Z-Mod add?** **Z-Mod** (`ghzserg/zmod`) installs as an extension layer on top of stock firmware rather than completely replacing it. On your **AD5X** (`192.168.1.105`), it exposes the full open-source Klipper ecosystem (Moonraker API on port `7125`, Fluidd, Mainsail, GuppyScreen, SSH, macros, and AFC multi-color IFS slot mapping).
- **What should RoamForge support?** A unified `PrinterDriver` interface supporting **Moonraker/Klipper** (primary, for Z-Mod / Klipper-mod printers) and **Stock FlashForge LAN API** (secondary, ports `8898`/`8899` with CheckCode authentication for unmodified printers).
- **Slicing strategy in Flutter:** Use your installed **Flash Studio / Orca-Flashforge JSON profiles** directly with a cross-platform slicing backend (e.g., **OrcaSlicer CLI** headless engine on desktop, optional remote slicing server for mobile/web) paired with a native **Flutter UI + 3D/G-code viewer + printer controller**.

---

## 2. FlashForge Firmware: Stock vs. Z-Mod

| Feature | Stock FlashForge Firmware (AD5M / 5M Pro / AD5X) | Z-Mod (`ghzserg/zmod`) on AD5X | Alternative (`xblax` Klipper Mod — AD5M/5M Pro) |
| :--- | :--- | :--- | :--- |
| **Core Motion Firmware** | Modified, closed-source **Klipper** (Allwinner T113-S3) | Stock Klipper + Z-Mod extension layer | Upstream open-source Klipper (dual-boot) |
| **Moonraker API (`:7125`)** | No | **Yes** | Yes |
| **Web UIs** | FlashForge proprietary / cloud | **Fluidd** & **Mainsail** | Mainsail (`:4000`) & Fluidd (`:4001`) |
| **Touchscreen UI** | Stock FlashForge UI | Stock UI **or GuppyScreen** (saves RAM) | Stock UI, KlipperScreen, or GuppyScreen |
| **SSH Access** | Locked | Yes | Yes |
| **AD5X Multi-Color (IFS)** | Proprietary UI / Orca-Flashforge | **AFC Panel** mapping IFS slots `1–4` → `E0–E3` | Not targeted at AD5X IFS |
| **Reversibility** | Factory default | Removable (installed via USB update on top of stock) | Removable / dual-boot |

### Why this matters for RoamForge
Because **even stock AD5X/AD5M printers speak Klipper-flavored G-code** (`gcode_flavor: klipper`, `M83` relative extrusion), a single set of G-code templates and slicing profiles works for both **stock** and **Z-Mod** machines. Only the **network transport / control protocol** differs.

---

## 3. Your Current Printer Stack (Z-Mod AD5X)

From your installed profiles and report, your printer is configured as:

- **Model:** FlashForge AD5X (`220 × 220 × 220 mm`, single extruder with 4-slot IFS multi-material system)
- **Moonraker Host:** `192.168.1.105:7125` (from `Flashforge AD5X 0.4 ZMOD.json`)
- **Web UI Host:** `192.168.1.105`
- **Reported Software Versions:**
  - **Fluidd:** `v1.38.2`
  - **Mainsail:** `v2.20.0`
  - **GuppyScreen:** `v0.1.63`
  - **Klipper / klippy:** `14.45-14-gf976e650`
  - **Moonraker (`moon`):** `0.10.1-44-g6bd773a8`

### AD5X IFS / AFC Multi-Color Notes (Z-Mod)
- All 4 physical slots on the IFS unit (`1–4`) feed into the **single extruder** and are mapped in Z-Mod as **AFC lanes `E0` through `E3`**.
- Enabled via `SAVE_ZMOD_DATA AFC=1` in the Klipper console (and plugins like `zmod_afcplus` in newer builds).
- The `COLOR` macro reports active extruder/IFS state (`IFS: True`), material types, and colors.
- Dual-IFS hardware mods ("IFS Jacker") expose `IFS 1` and `IFS 2` as `E0–E7`.
- For Spoolman integration, lane/tool change macros (`_CHANGE_FILAMENT` or toolchanger hooks) must deduct filament from the matching spool ID.

---

## 4. Network Control Protocols

### A. Moonraker / Klipper API (Primary — Z-Mod & Modded Printers)

- **WebSocket JSON-RPC 2.0:** `ws://<printer_ip>:7125/websocket`
- **HTTP REST API:** `http://<printer_ip>:7125` (required for binary file uploads)

Key endpoints and methods:

| Operation | Transport | Method / Endpoint | Notes |
| :--- | :--- | :--- | :--- |
| Printer info | WS / HTTP | `printer.info` | Firmware state, hostname, software version |
| List objects | WS / HTTP | `printer.objects.list` | Discover available Klipper objects & macros |
| One-shot status | WS / HTTP | `printer.objects.query` | e.g. `{"objects": {"toolhead": ["position", "status"], "print_stats": null}}` |
| Live telemetry | WS | `printer.objects.subscribe` | Pushes `notify_status_update` diffs in real time |
| Run G-code / macro | WS / HTTP | `printer.gcode.script` | Sends arbitrary G-code or Z-Mod macros (`COLOR`, `G28`, etc.) |
| Upload G-code | HTTP POST | `/server/files/upload` | `multipart/form-data` with `file` and optional `print=true` |
| Start print | WS / HTTP | `printer.print.start` | `{"filename": "part.gcode"}` |
| Pause / Resume / Cancel | WS / HTTP | `printer.print.pause` / `resume` / `cancel` | Job control |

Example subscription payload:
```json
{
  "jsonrpc": "2.0",
  "method": "printer.objects.subscribe",
  "params": {
    "objects": {
      "toolhead": ["position", "status"],
      "print_stats": ["filename", "state", "print_duration"],
      "heater_bed": ["temperature", "target"],
      "extruder": ["temperature", "target"]
    }
  },
  "id": 1
}
```

### B. Stock FlashForge LAN API (Secondary — Unmodified Printers)

Modern stock FlashForge firmware (AD5M, AD5M Pro, AD5X) uses a hybrid local protocol requiring **LAN Only Mode** enabled on the printer touchscreen:

| Port | Protocol | Purpose | Auth |
| :--- | :--- | :--- | :--- |
| `8898` | HTTP REST (JSON) | Status polling, telemetry, file management, job control, AD5X IFS slot status | **CheckCode** + Serial Number (`SN...`) from Settings → Network |
| `8899` | Raw TCP | Legacy/direct text M-code & G-code command streaming | None / LAN session |
| `8080` | HTTP MJPEG | Live camera stream (varies by model/config) | None |

---

## 5. Audit of Locally Installed FlashForge Software & Profiles

### Installation Paths
- **Application:** `C:\Program Files\Flashforge\Flash Studio Desktop` (Orca-Flashforge v2.4.2 fork)
  - Slicer engine: `Orca-Flashforge.dll` (~139 MB)
  - Networking library: `FlashNetwork.dll` (~4.2 MB)
  - OpenCASCADE STEP/CAD libs (`TKSTEP*.dll`), shaders, printer STL models, bed textures
- **User & System Profiles:** `C:\Users\Sean\AppData\Roaming\Orca-Flashforge`
  - **System FlashForge machines:** Adventurer 3, Adventurer 5M / 5M Pro / A5, **AD5X**, Creator 5 / Pro, Guider 2s / 3 Ultra / 4 / 4 Pro (`0.25`, `0.4`, `0.6`, `0.8 mm` nozzles)
  - **Process presets:** `137` JSON files
  - **Filament presets:** `700` JSON files (+ `OrcaFilamentLibrary`)
  - **User machine presets:**
    - `Flashforge AD5X 0.4 ZMOD.json` (`192.168.1.105:7125`)
    - `Flashforge AD5X 0.4 nozzle - Copy.json` (`192.168.1.105:7125`)

### OrcaSlicer Profile Inheritance Chain
RoamForge should implement a recursive JSON inheritance resolver (`inherits` key) to load these presets faithfully:

```text
fdm_machine_common.json
  └─ fdm_flashforge_common.json
       └─ fdm_adventurer5m_common.json
            └─ Flashforge Adventurer 5M Pro 0.4 Nozzle.json
                 └─ Flashforge AD5X 0.4 nozzle.json
                      └─ Flashforge AD5X 0.4 ZMOD.json  (User override)
```

### Key AD5X Profile Values
- **Printable area:** `0x0`, `220x0`, `220x220`, `0x220` | **Height:** `220 mm`
- **Motion limits:** X/Y speed `600 mm/s`, Z `20 mm/s`, E `30 mm/s`; X/Y/travel/extruding accel `20000 mm/s²`; Z accel `500 mm/s²`; jerk X/Y `9`, Z `3`, E `2.5`
- **Extruder:** Direct Drive Standard, retraction `0.8 mm` @ `30 mm/s`, z-hop `0.4 mm` (`Auto Lift`), wipe `2 mm`
- **Capabilities:** `single_extruder_multi_material: 1`, `auxiliary_fan: 1`, `support_air_filtration: 1`, `support_chamber_temp_control: 1`, `support_multi_bed_types: 1`
- **Embedded thumbnails:** `140x110/PNG`
- **Default start G-code:**
  ```gcode
  M190 S[bed_temperature_initial_layer_single]
  M109 S[nozzle_temperature_initial_layer]
  G90
  M83
  G1 Z2 F6000
  G1 X50 Y-1 Z0.25 F9000
  G1 X70 E3 F900
  G1 X200 E10 F1800
  G0 Y-1.4
  G1 X130 E5 F1800
  G92 E0
  T[initial_no_support_extruder]
  ```
- **Default end G-code:**
  ```gcode
  G1 E-3 F3600
  G0 X50 Y50 F30000
  M104 S0 ; turn off temperature
  ```
- **Sample AD5X process defaults (`0.20mm Standard @FF AD5X.json`):** `enable_prime_tower: 1`, `exclude_object: 1`, `support_type: tree(auto)`, `brim_type: auto_brim`, `initial_layer_print_height: 0.25`, `elefant_foot_compensation: 0.1`
- **Sample AD5X filament (`Flashforge HS PLA @FF AD5X.json`):** nozzle `215/210 °C`, bed `60 °C`, pressure advance `0.0325`

---

## 6. Cross-Platform Slicing Options for Flutter

Writing a production-grade slicer (Arachne walls, tree supports, variable layer height, gyroid infill, multi-color purge towers, STEP tessellation) purely in Dart is impractical. The viable options are:

| Approach | Pros | Cons | Best For |
| :--- | :--- | :--- | :--- |
| **A. OrcaSlicer CLI (Desktop) + Remote Slice Worker (Mobile/Web)** | 100% compatible with FlashForge Orca JSON profiles, full feature parity (tree supports, multi-color, prime tower), fast native C++ | Desktop requires `orca-slicer` binary; mobile/web needs a LAN/cloud slicing service (e.g., Docker with `xvfb-run`) | **Recommended for RoamForge** |
| **B. Hybrid: Dart G-code Viewer/Editor + External Slicer** | Works everywhere immediately with zero native binary dependencies; fast MVP | Users slice in Flash Studio / OrcaSlicer first | Good Phase 1 milestone |
| **C. Pure Dart Planar Slicer** | True standalone cross-platform binary with no external deps | Massive effort; lacks Arachne, tree supports, multi-material purge, and years of edge-case tuning | Only for simple/novelty slicing |

### OrcaSlicer CLI Reference (Headless)
Standard OrcaSlicer setting names replace underscores `_` with hyphens `-` (e.g., `layer_height` → `--layer-height`). Multi-value arguments are separated by `;`.

```powershell
# Windows (PowerShell) example
& "C:\Program Files\OrcaSlicer\orca-slicer.exe" `
  --load-settings "profiles\machine.json;profiles\process.json" `
  --load-filaments "profiles\pla.json" `
  --arrange 1 `
  --slice 1 `
  --export-3mf "output\print_ready.3mf" `
  --outputdir "output" `
  input_model.stl
```

Key flags:
- `--slice <0|1>` — slice plates (`1` = all plates)
- `--load-settings "<machine.json>;<process.json>"` — load printer & process profiles
- `--load-filaments "<f1.json>;<f2.json>"` — load one or more filaments (multi-color)
- `--filament-colour "#FF0000;#0000FF"` — override filament hex colors
- `--arrange 1` — auto-arrange models on build plate
- `--repair` — auto-repair non-manifold meshes
- `--outputdir <dir>` — destination directory for G-code output
- `--export-3mf <file>` — export sliced project `.3mf`
- `--pipe <path>` — stream live progress updates to a pipe/FIFO
- `--allow-newer-file` — ignore profile version mismatch warnings
- On headless Linux/Docker containers, wrap with `xvfb-run -a orca-slicer ...` if an X11 display handle is required.

> **Important note on Flash Studio Desktop:** The installed `Orca-Flashforge.dll` is a GUI/library build inside `Flash Studio Desktop` rather than a standalone `orca-slicer.exe`. Verify whether `flash studio.exe` supports CLI flags, or pair RoamForge with an official **OrcaSlicer** binary using the same FlashForge JSON profiles.

---

## 7. Recommended Flutter Architecture for RoamForge

Environment verified: **Flutter 3.41.9** (Dart 3.11.5) at `C:\tools\flutter\bin\flutter` (Windows, Chrome, Edge targets ready).

```text
lib/
├── core/
│   ├── models/            # Printer, PrintJob, Telemetry, FilamentSlot, Profile
│   └── config/            # App settings, saved printers, profile import paths
├── drivers/
│   ├── printer_driver.dart        # Abstract interface (connect, telemetry stream, upload, print, macro, camera)
│   ├── moonraker_driver.dart      # WS JSON-RPC 2.0 + HTTP multipart upload (Z-Mod / Klipper)
│   └── flashforge_lan_driver.dart # Port 8898 HTTP (CheckCode) + 8899 TCP (stock firmware)
├── profiles/
│   ├── profile_repository.dart    # Scans Orca-Flashforge / bundled JSON folders
│   └── profile_resolver.dart      # Recursive `inherits` merger (machine, process, filament)
├── slicer/
│   ├── slicer_service.dart        # Abstract interface (slice STL/3MF → G-code + thumbnail + metadata)
│   ├── orca_cli_slicer.dart       # Desktop subprocess wrapper (`Process.start`)
│   └── remote_slicer.dart         # Optional HTTP client for mobile/web slicing
└── ui/
    ├── dashboard/         # Live temps, print progress, camera feed, quick actions
    ├── printers/          # Printer list, add/discover, Moonraker vs Stock LAN toggle
    ├── control/           # Jog X/Y/Z, homing, fans, chamber/filtration, console, Z-Mod macros
    ├── afc/               # AD5X IFS slots (E0–E3) colors, materials, load/unload, mapping
    ├── slicer/            # Plate view, model import, profile/preset picker, G-code preview
    └── files/             # Remote G-code browser, thumbnail viewer, upload & start
```

### Suggested Phased Roadmap
1. **Phase 1 — Printer Controller (Z-Mod / Moonraker First)**
   - Connect to `192.168.1.105:7125` via WebSocket JSON-RPC 2.0.
   - Live dashboard (nozzle/bed/chamber temps, progress, ETA, MJPEG camera).
   - Motion/jog, homing, print pause/resume/cancel, console & Z-Mod macro buttons.
   - AD5X IFS/AFC slot viewer (`E0–E3`).
   - G-code file browser + upload (`POST /server/files/upload`) + start print.
2. **Phase 2 — Profile Library & G-Code Preview**
   - Recursive JSON profile resolver importing directly from `Orca-Flashforge` or bundled presets.
   - G-code parser, embedded `140x110` PNG thumbnail extractor, and layer-by-layer 2D/3D preview.
   - Start/end G-code template inspector with variable substitution preview.
3. **Phase 3 — Integrated Slicing**
   - Desktop `OrcaSlicer` CLI runner using resolved FlashForge profiles + progress parsing.
   - One-click **Slice → Upload → Print** pipeline.
   - Optional lightweight Docker remote slicing worker so mobile/web clients can slice too.
4. **Phase 4 — Stock FlashForge LAN Driver**

---

## 8. Planned GPU 3D Viewport (Rust + `wgpu`)

To match Flash Studio / OrcaSlicer 60-120 FPS performance on very large STLs (200k-500k+ triangles) and dense G-code toolpaths across every target platform:

- **Renderer:** Single shared Rust crate using `wgpu`
  - Windows: DirectX 12 / Vulkan
  - Linux: Vulkan
  - macOS: Metal
  - Android: Vulkan (OpenGL ES fallback)
  - Web: WebGPU / WebGL2 (compiled to WASM)
- **Flutter Integration:**
  - Native (Android, Windows, Linux, macOS): `flutter_rust_bridge` + shared GPU texture rendered directly by Flutter's `Texture` widget (zero pixel copies).
  - Web: WASM module rendering to an HTML `<canvas>` inside `HtmlElementView`.
- **Pipeline Advantages:**
  - Upload STL vertex buffers and G-code segment buffers to GPU VRAM once on load.
  - Camera orbit/zoom sends only a 64-byte view-projection matrix (no CPU vertex transforms or sorting).
  - Hardware Z-buffer removes painter's algorithm overlap artifacts and eliminates per-frame depth sorting.
  - Layer slider simply updates the draw range index (`0..layerOffset[n]`) on the GPU for instant scrubbing.
- **CI Trade-off:** Adds Rust toolchain and cross-target setup in GitHub Actions (worth tackling as a dedicated `v1.4.0` milestone).
   - Implement `FlashforgeLanDriver` (HTTP `:8898` with Serial + CheckCode, TCP `:8899`).
   - Auto-discovery and graceful feature flags (e.g., hiding macros/console when on stock firmware).

---

## 9. Planned Headless OrcaSlicer Core (`SLIC3R_GUI=0`)

OrcaSlicer's upstream `CMakeLists.txt` supports compiling its C++ slicing engine headlessly without wxWidgets, GTK3, WebKitGTK 4.1, Mesa/LLVM, or `xvfb`:

- `-DSLIC3R_GUI=0` (removes GUI/OpenGL/wxWidgets/WebKitGTK/GTK)
- `-DSLIC3R_CAD=0` (removes OCCT/SolveSpace CAD tab)
- `-DSLIC3R_OPENVDB=0` (removes OpenVDB SLA hollowing)

**Why this matters:**
- **Android:** replaces `proot` + Ubuntu 24.04 rootfs + WebKitGTK (~980 MB) with a single native binary/library (~25-50 MB).
- **iOS:** statically linked XCFramework allows fast, native on-device slicing (no VM/JIT/signing issues).
- **Windows / Linux / macOS:** ~30-60 MB headless CLI with identical FlashForge output.
- **Server Docker:** ~80-150 MB container instead of ~1.2 GB.

**Local test workspace:** `P:\Repositories\Apps\_orca_headless` (kept outside the RoamForge repository).

### Future Proposals: `wgpu` Renderer

1. **Zero-copy `Flutter Texture` plugin (all native platforms):**
   - Replace the `copy_texture_to_buffer` -> `memcpy` -> `ui.decodeImageFromPixels` CPU readback round-trip with a shared GPU texture exposed through Flutter's `Texture` widget:
     - Windows: D3D11 / DXGI shared texture
     - Android: `AHardwareBuffer` / `SurfaceTexture`
     - Linux: EGL / DMA-BUF
     - macOS / iOS: Metal / `IOSurface`
   - Keeps full frame rendering strictly on the GPU with zero PCIe/RAM copy overhead during orbiting or layer scrubbing.
2. **iOS & Web `wgpu` targets:**
   - **iOS:** compile `native/roamforge_renderer` as a `staticlib` XCFramework (`aarch64-apple-ios` + simulator slice) and load via `DynamicLibrary.process()`.
   - **Web:** compile a `wasm-pack` / WebGPU build (`native/roamforge_renderer/pkg/`, gitignored) with a JS interop bridge so browsers can use the same `wgpu` shaders when WebGPU is available, falling back to the pure-Dart Canvas + isolate projection path otherwise.

---

## 10. Sources & References

- **Z-Mod (FlashForge AD5M / AD5X Klipper Extension):** <https://github.com/ghzserg/zmod> and <https://zmod.link>
- **Z-Mod AD5X IFS / AFC Mapping:** <https://github.com/ghzserg/zmod> (AFC / `zmod_afcplus` docs)
- **xblax Klipper Mod (AD5M / 5M Pro reference):** <https://github.com/xblax/flashforge_ad5m_klipper_mod>
- **FlashForge Local HTTP/TCP API Docs:** <https://github.com/Parallel-7/flashforge-api-docs>
- **Moonraker API Documentation (WebSocket & HTTP):** <https://moonraker.readthedocs.io/>
- **OrcaSlicer CLI Documentation:** <https://github.com/SoftFever/OrcaSlicer/wiki/Command-Line-Usage>
- **Local FlashForge files inspected on this machine:**
  - `C:\Program Files\Flashforge\Flash Studio Desktop`
  - `C:\Users\Sean\AppData\Roaming\Orca-Flashforge\system\Flashforge\`
  - `C:\Users\Sean\AppData\Roaming\Orca-Flashforge\user\default\machine\Flashforge AD5X 0.4 ZMOD.json`
