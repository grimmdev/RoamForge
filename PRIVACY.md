# RoamForge Privacy Policy

Last updated: January 1, 2027

RoamForge is an open-source 3D printer controller and slicer frontend published by grimmdev under the MIT License. This policy explains what data RoamForge stores, processes, and transmits.

## Summary

- RoamForge has no developer-operated backend, analytics, telemetry, crash reporting, or advertising SDKs.
- All user data stays on your device or is sent directly to printers, servers, or model catalogs that you choose to configure or browse.

## Data Stored Locally

RoamForge stores the following data locally on your device so the workspace works across sessions:

- Printer connection details (host, port, protocol, check codes, or API keys)
- Slicer presets, print scripts, filament spools, and print history
- Application preferences and optional local MCP server configuration

Sensitive local persistence uses hybrid post-quantum encryption (`X25519 + ML-KEM-768 + HKDF-SHA256 + AES-256-GCM`) via `roamforge_core`. You can clear this data at any time by removing your printers, clearing app storage, or uninstalling the application.

## Data Processed and Transmitted

RoamForge only transmits data when you initiate a connection or action:

- **Your configured 3D printers:** Controls, temperature commands, status polling, camera snapshots/video streams, uploaded 3D models, and G-code files are exchanged directly between RoamForge and the printer address you configure (FlashForge LAN or Moonraker/Klipper).
- **Optional self-hosted RoamForge server:** If you configure a remote RoamForge Server URL (or use the Docker web app), models, slicing profiles, G-code, printer proxy requests, and optional camera snapshots are sent to that server you control.
- **Optional local MCP server:** Disabled by default on desktop. When you enable it, it binds to `127.0.0.1` and only exposes the tools you toggle on, with optional API key authentication.
- **Optional online model catalog search:** When you search public model catalogs (such as Printables), search queries are sent directly to those third-party services under their own privacy policies.
- **Optional local slicing profile downloads:** When you choose to download OrcaSlicer profiles, requests are sent directly to the configured GitHub release URLs.

## Third-Party Data Sharing

RoamForge does not sell, rent, or share personal information with third parties. The developer does not receive copies of your printer credentials, models, G-code, camera feeds, or usage history.

## Children's Privacy

RoamForge does not knowingly collect personal information from anyone, including children under 13.

## Changes and Contact

Updates to this policy will be published at `https://github.com/grimmdev/RoamForge/blob/master/PRIVACY.md`.

For privacy questions, open an issue at https://github.com/grimmdev/RoamForge/issues.
