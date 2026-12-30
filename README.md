# RoamForge

[![Latest Release](https://img.shields.io/github/v/release/grimmdev/RoamForge?label=release&style=flat-square)](https://github.com/grimmdev/RoamForge/releases/latest)
[![Downloads](https://img.shields.io/github/downloads/grimmdev/RoamForge/total?label=downloads&style=flat-square)](https://github.com/grimmdev/RoamForge/releases)
[![Platforms](https://img.shields.io/badge/platforms-Android%20%7C%20iOS%20%7C%20Windows%20%7C%20Linux%20%7C%20macOS%20%7C%20Web-blue?style=flat-square)](https://github.com/grimmdev/RoamForge/releases)
[![Zapstore](https://img.shields.io/badge/Zapstore-Android-7C3AED?style=flat-square)](https://zapstore.dev/apps/io.grimmdev.roamforge)
[![Scoop](https://img.shields.io/badge/Scoop-Windows-2563EB?style=flat-square)](https://github.com/grimmdev/RoamForge/blob/master/bucket/roamforge.json)
[![Homebrew](https://img.shields.io/badge/Homebrew-macOS-F59E0B?style=flat-square)](https://github.com/grimmdev/RoamForge/blob/master/Casks/roamforge.rb)
[![AltStore / SideStore](https://img.shields.io/badge/AltStore%20%2F%20SideStore-iOS-0EA5E9?style=flat-square)](https://raw.githubusercontent.com/grimmdev/RoamForge/master/altstore.json)
[![Server Image](https://img.shields.io/badge/docker-ghcr.io%2Fgrimmdev%2Froamforge--server-2496ED?style=flat-square)](https://github.com/grimmdev/RoamForge/pkgs/container/roamforge-server)
[![GitHub](https://img.shields.io/badge/source-GitHub-181717?style=flat-square)](https://github.com/grimmdev/RoamForge)
[![License](https://img.shields.io/badge/license-MIT-green?style=flat-square)](LICENSE)
[![Ko-fi](https://img.shields.io/badge/support-Ko--fi-FF5E5B?style=flat-square)](https://ko-fi.com/grimmdev)
[![Discord](https://img.shields.io/badge/community-Discord-5865F2?style=flat-square)](https://discord.gg/9sbGyYCQ4S)
[![RoamForge MCP server – quality and maintenance score on Glama](https://glama.ai/mcp/servers/grimmdev/RoamForge/badges/score.svg)](https://glama.ai/mcp/servers/grimmdev/RoamForge)

RoamForge is a cross-platform app for controlling and slicing for FlashForge 3D printers on Android, iOS, Windows, Linux, macOS, and Web. It works with both Klipper/Moonraker setups (like Z-Mod) and unmodified stock FlashForge printers over your local network.

<p>
  <a href="https://zapstore.dev/apps/io.grimmdev.roamforge"><img src="https://zapstore.dev/public/get-it-on-zapstore.svg" alt="Get it on Zapstore" height="48"></a>
  <a href="https://github.com/grimmdev/RoamForge/blob/master/bucket/roamforge.json"><img src="docs/badges/scoop.svg" alt="Install with Scoop" height="48"></a>
  <a href="https://github.com/grimmdev/RoamForge/blob/master/Casks/roamforge.rb"><img src="docs/badges/homebrew.svg" alt="Install with Homebrew" height="48"></a>
  <a href="https://raw.githubusercontent.com/grimmdev/RoamForge/master/altstore.json"><img src="docs/badges/altstore.svg" alt="Get it on AltStore" height="48"></a>
</p>

## Screenshots

| Home | Control |
| :---: | :---: |
| ![Home dashboard](docs/screenshots/home.png) | ![Printer controls](docs/screenshots/control.png) |

| Slice Workspace | Manage (Printers & Inventory) |
| :---: | :---: |
| ![Slice workspace](docs/screenshots/slice.png) | ![Manage printers](docs/screenshots/manage.png) |

| Filament Inventory | Settings |
| :---: | :---: |
| ![Filament inventory](docs/screenshots/inventory.png) | ![Settings screen](docs/screenshots/settings.png) |

<p align="center">
  <img src="docs/screenshots/mobile_home.png" alt="Mobile Home layout" width="300" />
</p>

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

RoamForge uses a built-in headless OrcaSlicer (`libslic3r`) library bundled directly inside the app and server image—no Ubuntu `proot` runtime, no ~1 GB AppImage download, and no separate OrcaSlicer install needed:

1. **Built-in on-device slicing (Android `arm64-v8a`, Windows, Linux, macOS):** Slices locally in the background using the bundled native library and your selected FlashForge printer, filament, and quality profiles.
2. **RoamForge Server (Docker / Web / remote slicing):** The Docker image in [server/README.md](server/README.md) bundles the same native slicer library along with the full web UI and optional MCP endpoint. Mobile, desktop, and web clients can point to it under **Slice Settings > Machine & Profile**.

The build plate viewport uses a cross-platform Rust + `wgpu` GPU 3D renderer by default on native platforms, with a Canvas 2D fallback. You can also open already-sliced G-code files to preview layers and upload them to your printer.

## Install

- **All platforms (including Linux `.tar.gz`):** Download directly from [GitHub Releases](https://github.com/grimmdev/RoamForge/releases/latest).
- **Android — Zapstore:** Install from [zapstore.dev/apps/io.grimmdev.roamforge](https://zapstore.dev/apps/io.grimmdev.roamforge) (`io.grimmdev.roamforge`). Updates automatically when new releases are published.
- **Windows — Scoop:**
  ```powershell
  scoop bucket add roamforge https://github.com/grimmdev/RoamForge
  scoop install roamforge
  ```
  Update later with `scoop update roamforge`.
- **Windows — WinGet:** Submission pending review ([PR #522302](https://github.com/microsoft/winget-pkgs/pull/522302)). Once merged, install with:
  ```powershell
  winget install grimmdev.RoamForge
  ```
- **macOS — Homebrew Cask:**
  ```bash
  brew tap grimmdev/roamforge https://github.com/grimmdev/RoamForge
  brew install --cask roamforge
  ```
  Because macOS builds are currently unsigned, you may need to allow the app once in **System Settings > Privacy & Security** on first launch.
- **iOS — AltStore / SideStore:** Open AltStore or SideStore, go to **Sources > +**, and add:
  ```
  https://raw.githubusercontent.com/grimmdev/RoamForge/master/altstore.json
  ```
  Then install **RoamForge** (sideloaded with your own Apple ID).

## First Run

On first launch, RoamForge checks for the FlashForge printer profile bundle. Old local slicer environments (`proot` / downloaded AppImage) are cleaned up automatically during migration. You can re-check for profile updates anytime under **Settings > Dependencies & Updates**.

## Running the Server with Docker

You can run the full web UI, OrcaSlicer backend, and optional MCP endpoint in one container:

```yaml
services:
  roamforge-server:
    image: ghcr.io/grimmdev/roamforge-server:latest
    container_name: roamforge-server
    restart: unless-stopped
    ports:
      - "8088:8088"
    environment:
      - SLICE_TIMEOUT_SEC=180
      - ENABLE_MCP=1
      # - ROAMFORGE_API_KEY=change-me
      # - PRINTER_URL=http://192.168.1.50:7125
      # - MCP_TOOLS=get_server_health,slice_stl,get_printer_status,get_camera_snapshot
```

Open `http://<server-ip>:8088` after starting it. For all environment variables and API details, see [server/README.md](server/README.md).

## Running From Source

Requires Flutter 3.41+ (Dart 3.11+).

```bash
flutter pub get
flutter run -d windows
flutter run -d linux
flutter run -d android
flutter run -d chrome
```

VS Code tasks are included in `.vscode/tasks.json` for building and running Windows, building and installing Android APKs, and running checks and tests.

Background firmware and API notes are in [RESEARCH.md](RESEARCH.md).

## Code Signing Policy

Free code signing provided by [SignPath.io](https://signpath.io/), certificate by [SignPath Foundation](https://signpath.org/).

- **Authors & Approvers:** `@grimmdev` (project maintainer)
- **Privacy Policy:** RoamForge does not transfer any personal or telemetry information to other networked systems unless specifically requested by the user (connecting to the user's own printer, self-hosted RoamForge Server, or public model catalog / GitHub release updates).
