# RoamForge

RoamForge is a cross-platform app for controlling and slicing for FlashForge 3D printers on Android, Windows, and Linux. It works with both Klipper/Moonraker setups (like Z-Mod) and unmodified stock FlashForge printers over your local network.

## Downloads

Pre-built releases for Android, Windows, and Linux are available on the [GitHub Releases](https://github.com/grimmdev/RoamForge/releases) page.

If you want to support development, you can buy a coffee on [Ko-fi](https://ko-fi.com/grimmdev).

## What It Does

- **Manage multiple printers:** Save as many printers as you have, give each one its own icon and color, and switch between them directly from the Home header.
- **Klipper and stock LAN support:** Connect to Moonraker printers or stock FlashForge printers on your network without needing to flash custom firmware.
- **Live camera and printer screen:** Automatically picks up attached webcams. On Z-Mod printers with remote screen enabled, you can also view and tap the printer display right from the app.
- **Full printer controls:** Jog X/Y/Z, home axes, tune fan, speed, flow, and Z-offset, restart firmware, trigger E-stop, run macros, switch filament slots, and send G-code commands.
- **Presets and custom scripts:** Save reusable nozzle/bed temperature presets and custom G-code scripts that can optionally run automatically when a printer connects.
- **Built-in slice workspace:** Import STL or G-code files into an interactive 3D build plate, adjust print settings in a collapsible panel, preview layers with estimated filament weight and print time, and upload straight to your printer.
- **Clean theming:** Supports System, Light, Dark, AMOLED true black, Dynamic Color, and custom accent colors.
- **AI tool access:** Desktop and server builds include an optional MCP server with per-tool toggles for printer status, camera snapshots, controls, slicing, presets, and scripts.
- **Private by default:** Saved printer info, presets, scripts, and settings stay encrypted on your device.

## Slicing

RoamForge slices using OrcaSlicer so print output stays reliable:

1. **Self-hosted slice server (Android, Windows, Linux):** Run the headless Docker setup in [server/README.md](server/README.md), then paste its URL into the Slice workspace under **Machine & Profile**.
2. **Local OrcaSlicer (Windows, Linux):** If OrcaSlicer is installed on your computer, RoamForge can use it directly without a server.

You can also open already-sliced G-code files to preview layers and upload them to your printer.

## First Run

On first launch, RoamForge checks for the FlashForge profile bundle and slicer setup. You can re-check or update anytime under **Settings > Dependencies & Updates**.

## Running From Source

Requires Flutter 3.41+ (Dart 3.11+).

```bash
flutter pub get
flutter run -d windows
flutter run -d linux
flutter run -d android
```

VS Code tasks are included in `.vscode/tasks.json` for building and running Windows, building and installing Android APKs, and running checks and tests.

## Links

- Source code: [github.com/grimmdev/RoamForge](https://github.com/grimmdev/RoamForge)
- Latest builds: [GitHub Releases](https://github.com/grimmdev/RoamForge/releases)
- Self-hosted slice server: [server/README.md](server/README.md)
- Firmware and API notes: [RESEARCH.md](RESEARCH.md)
- Support: [ko-fi.com/grimmdev](https://ko-fi.com/grimmdev)
