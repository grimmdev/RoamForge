# RoamForge

RoamForge is a cross-platform Flutter app for controlling and slicing for FlashForge 3D printers. It targets Android, Windows, and Linux, and supports both Klipper/Moonraker setups (like Z-Mod) and unmodified stock FlashForge printers over LAN.

## Features

- **Multiple printers with custom icons and colors:** Add as many printers as you need, pick a Material icon and color for each, and switch between them right from the Home header.
- **Klipper/Moonraker and stock LAN support:** Works over Moonraker WebSocket + HTTP (`:7125`) or FlashForge's stock LAN protocol (HTTP `:8898` with Serial Number and CheckCode, plus TCP `:8899` fallback).
- **Live camera and interactive printer screen:** Auto-discovers webcams from Moonraker's `/server/webcams/list`. On Z-Mod printers with `WEB_SCREEN=1`, it also picks up the `/screen/` stream and forwards taps and drags straight to the printer's display. Both show side by side on wide screens and include an expand button.
- **Controls and remote display deck:** X/Y/Z jogging, homing, part fan slider, speed and flow sliders, Z-offset babystepping, firmware restart, E-stop, Klipper macro chips, multi-material slot switching, and a G-code console.
- **Custom G-code scripts:** Save reusable scripts and toggle auto-execute on connect.
- **Custom temperature presets:** Create, edit, apply, and delete your own nozzle and bed temperature presets. Thermal icons shift color based on live temperature.
- **3D slice workspace:** Import STL files (ASCII or binary) and G-code files into an interactive 3D viewport with orbit, zoom, wireframe, travel moves, and a layer slider. Adjust quality, strength, supports, brim, skirt, speed, and cooling settings, then upload and print directly.
- **Material 3 theming:** Supports System, Light, Dark, AMOLED pure black, Dynamic Color, and custom accent seed colors.
- **Encrypted local storage:** Saved printers, CheckCodes, scripts, presets, and settings are encrypted on disk using X-Wing (ML-KEM-768 + X25519) with AES-256-GCM and the root seed kept in OS secure storage.

## Slicing Backend

RoamForge uses real OrcaSlicer output so prints come out clean and reliable. You can run it in either of two ways:

1. **RoamForge Slice Server (works on Android, Windows, and Linux):** Start the headless Docker service in [`server/`](server/README.md) with `docker compose up -d --build`, then enter its URL under **Slice > Settings > Remote Slicer Worker URL**.
2. **Local OrcaSlicer CLI (optional, desktop only):** If official `orca-slicer` is installed on Windows or Linux, RoamForge detects it and can slice locally.

If you already have G-code sliced elsewhere, you can preview layers and upload it straight to your printer without configuring a slicer backend.

## First Run

When the app opens for the first time, it checks your local FlashForge profile bundle and slicer backend status. You can install updates or re-check anytime from **Printers > Dependencies & Updates**.

## Running From Source

Requirements: Flutter 3.41+ (Dart 3.11+).

```bash
flutter pub get
flutter run -d windows   # Desktop (Windows)
flutter run -d linux     # Desktop (Linux)
flutter run -d android   # Android device or emulator
```

VS Code tasks are included in `.vscode/tasks.json` for running on Windows, building debug/release Windows binaries, building Android APKs, installing via `adb`, and running `flutter analyze` + `flutter test`.

## Project Layout

```text
lib/
  core/        App state, encrypted store, dependency manager, models
  drivers/     PrinterDriver interface, MoonrakerDriver, FlashforgeLanDriver
  profiles/    Baseline FlashForge machine, process, and filament presets
  slicer/      STL parser, G-code parser, slice client (server / OrcaSlicer CLI)
  theme/       Material 3 theme builder
  ui/          Screens (Home, Control, Slice, Printers, Bootstrap) and widgets
server/        Dockerized headless OrcaSlicer FastAPI backend
test/          Unit and widget tests
```

## Research Notes

Background research on stock FlashForge firmware, Z-Mod, local APIs, and locally inspected profile structures is documented in [RESEARCH.md](RESEARCH.md).
