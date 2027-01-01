# WebAssembly Slicer Runtime Notice

The prebuilt files in this folder (`engine-st.wasm`, `engine-st.mjs`, `host*.js`, `manifest.json`)
are derived from:

- **OrcaSlicer** (`libslic3r`) — AGPL-3.0
- **Muon3D Slicer Engine** (`https://github.com/Muon-3D/muon3d-slicer-engine`) — AGPL-3.0

These files are loaded in an isolated Web Worker over the message protocol and remain governed by
the GNU Affero General Public License v3.0 (AGPL-3.0). They are distributed separately from
RoamForge's MIT-licensed UI code.
