pub mod crypto;
pub mod driver;
pub mod gcode;
pub mod mcp;
pub mod models;
pub mod runtime;
pub mod slicer;
pub mod stl;
pub mod store;

pub use crypto::{
    decrypt_hybrid, encrypt_hybrid, CryptoError, HybridPqEnvelope, HybridPqKeypair,
    HybridPqPublicKey, HYBRID_PQ_ALG, HYBRID_PQ_VERSION,
};
pub use driver::{flashforge_tcp, moonraker};
pub use gcode::{analyze_gcode, parse_gcode_full, GcodeLayerData, GcodeMove, GcodeSummary, GcodeToolpathData};
pub use mcp::{mcp_tools, McpToolDef};
pub use models::*;
pub use runtime::RoamForgeRuntime;
pub use slicer::{SliceJobOptions, SliceResult, SlicerEngine, SlicerError};
pub use stl::{parse_stl_full, parse_stl_summary, StlError, StlMeshData, StlSummary, StlTriangle};
pub use store::{AppDataStore, GcodeScript, PrintHistoryEntry, SpoolRecord, TempPreset, TempSample};

/// Semantic version of the headless Rust core crate.
pub fn roamforge_core_version() -> &'static str {
    env!("CARGO_PKG_VERSION")
}

// --- C-ABI exports for Flutter dart:ffi (Android / iOS / Windows / Linux / macOS) ---

use std::ffi::{c_char, CString};

fn into_c_string(s: String) -> *mut c_char {
    CString::new(s)
        .unwrap_or_else(|_| CString::new("{\"error\":\"interior nul byte\"}").unwrap())
        .into_raw()
}

#[no_mangle]
pub extern "C" fn rf_core_version() -> *const c_char {
    concat!(env!("CARGO_PKG_VERSION"), "\0").as_ptr() as *const c_char
}

/// Frees a string allocated and returned by `rf_core_*` functions.
///
/// # Safety
/// `ptr` must be null or a pointer previously returned by this library.
#[no_mangle]
pub unsafe extern "C" fn rf_core_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        drop(CString::from_raw(ptr));
    }
}

/// Parses binary or ASCII STL bytes and returns a JSON `StlSummary` (or `{"error": ...}`).
///
/// # Safety
/// `bytes` must be valid for `len` readable bytes when `len > 0`.
#[no_mangle]
pub unsafe extern "C" fn rf_core_inspect_stl_json(bytes: *const u8, len: usize) -> *mut c_char {
    if bytes.is_null() || len == 0 {
        return into_c_string(r#"{"error":"empty STL buffer"}"#.to_string());
    }
    let slice = std::slice::from_raw_parts(bytes, len);
    match parse_stl_summary(slice) {
        Ok(sum) => into_c_string(serde_json::to_string(&sum).unwrap_or_else(|e| {
            serde_json::json!({ "error": e.to_string() }).to_string()
        })),
        Err(err) => into_c_string(serde_json::json!({ "error": err.to_string() }).to_string()),
    }
}

/// Analyzes UTF-8 G-code bytes and returns a JSON `GcodeSummary`.
///
/// # Safety
/// `text` must be valid for `len` readable bytes when `len > 0`.
#[no_mangle]
pub unsafe extern "C" fn rf_core_analyze_gcode_json(text: *const u8, len: usize) -> *mut c_char {
    if text.is_null() || len == 0 {
        return into_c_string(serde_json::to_string(&GcodeSummary::default()).unwrap());
    }
    let slice = std::slice::from_raw_parts(text, len);
    let s = String::from_utf8_lossy(slice);
    let summary = analyze_gcode(&s);
    into_c_string(serde_json::to_string(&summary).unwrap_or_else(|e| {
        serde_json::json!({ "error": e.to_string() }).to_string()
    }))
}

/// Returns the canonical MCP tool registry as a JSON array.
#[no_mangle]
pub extern "C" fn rf_core_mcp_tools_json() -> *mut c_char {
    let tools = mcp_tools();
    into_c_string(serde_json::to_string(&tools).unwrap_or_else(|_| "[]".to_string()))
}

/// Parses a FlashForge TCP `M105` reply into `{"nozzle": ..., "bed": ...}`.
///
/// # Safety
/// `text` must be valid for `len` readable bytes when `len > 0`.
#[no_mangle]
pub unsafe extern "C" fn rf_core_ff_parse_m105_json(text: *const u8, len: usize) -> *mut c_char {
    if text.is_null() || len == 0 {
        return into_c_string(r#"{"nozzle":null,"bed":null}"#.to_string());
    }
    let slice = std::slice::from_raw_parts(text, len);
    let s = String::from_utf8_lossy(slice);
    let (nozzle, bed) = flashforge_tcp::parse_m105(&s);
    into_c_string(
        serde_json::json!({ "nozzle": nozzle, "bed": bed }).to_string(),
    )
}

/// Parses a FlashForge TCP `M27` reply into progress percent (0..100), or -1.0 if unparseable.
///
/// # Safety
/// `text` must be valid for `len` readable bytes when `len > 0`.
#[no_mangle]
pub unsafe extern "C" fn rf_core_ff_parse_m27_progress(text: *const u8, len: usize) -> f64 {
    if text.is_null() || len == 0 {
        return -1.0;
    }
    let slice = std::slice::from_raw_parts(text, len);
    let s = String::from_utf8_lossy(slice);
    flashforge_tcp::parse_m27_progress(&s).unwrap_or(-1.0)
}

/// Generates a fresh hybrid `X25519 + ML-KEM-768` keypair as JSON.
#[no_mangle]
pub extern "C" fn rf_core_pq_generate_keypair_json() -> *mut c_char {
    let kp = HybridPqKeypair::generate();
    into_c_string(serde_json::to_string(&kp).unwrap_or_else(|e| {
        serde_json::json!({ "error": e.to_string() }).to_string()
    }))
}

/// Encrypts `plaintext` bytes using a JSON-encoded `HybridPqPublicKey`.
/// Returns a JSON-encoded `HybridPqEnvelope` (or `{"error": ...}`).
///
/// # Safety
/// Both pointers must be valid for their given lengths when non-zero.
#[no_mangle]
pub unsafe extern "C" fn rf_core_pq_encrypt_json(
    pubkey_json: *const u8,
    pubkey_len: usize,
    plaintext: *const u8,
    plaintext_len: usize,
) -> *mut c_char {
    if pubkey_json.is_null() || pubkey_len == 0 {
        return into_c_string(r#"{"error":"empty pubkey"}"#.to_string());
    }
    let pk_slice = std::slice::from_raw_parts(pubkey_json, pubkey_len);
    let pk: HybridPqPublicKey = match serde_json::from_slice(pk_slice) {
        Ok(v) => v,
        Err(e) => return into_c_string(serde_json::json!({ "error": e.to_string() }).to_string()),
    };
    let pt_slice = if plaintext.is_null() || plaintext_len == 0 {
        &[]
    } else {
        std::slice::from_raw_parts(plaintext, plaintext_len)
    };
    match encrypt_hybrid(&pk, pt_slice) {
        Ok(env) => into_c_string(serde_json::to_string(&env).unwrap_or_else(|e| {
            serde_json::json!({ "error": e.to_string() }).to_string()
        })),
        Err(e) => into_c_string(serde_json::json!({ "error": e.to_string() }).to_string()),
    }
}

/// Decrypts a JSON-encoded `HybridPqEnvelope` using a JSON-encoded `HybridPqKeypair`.
/// Returns `{"plaintext_b64": "..."}` (or `{"error": ...}`).
///
/// # Safety
/// Both pointers must be valid for their given lengths when non-zero.
#[no_mangle]
pub unsafe extern "C" fn rf_core_pq_decrypt_json(
    keypair_json: *const u8,
    keypair_len: usize,
    envelope_json: *const u8,
    envelope_len: usize,
) -> *mut c_char {
    if keypair_json.is_null() || keypair_len == 0 || envelope_json.is_null() || envelope_len == 0 {
        return into_c_string(r#"{"error":"empty keypair or envelope"}"#.to_string());
    }
    let kp_slice = std::slice::from_raw_parts(keypair_json, keypair_len);
    let kp: HybridPqKeypair = match serde_json::from_slice(kp_slice) {
        Ok(v) => v,
        Err(e) => return into_c_string(serde_json::json!({ "error": e.to_string() }).to_string()),
    };
    let env_slice = std::slice::from_raw_parts(envelope_json, envelope_len);
    let env: HybridPqEnvelope = match serde_json::from_slice(env_slice) {
        Ok(v) => v,
        Err(e) => return into_c_string(serde_json::json!({ "error": e.to_string() }).to_string()),
    };
    match decrypt_hybrid(&kp, &env) {
        Ok(bytes) => {
            use base64::Engine as _;
            let b64 = base64::engine::general_purpose::STANDARD.encode(&bytes);
            into_c_string(serde_json::json!({ "plaintext_b64": b64 }).to_string())
        }
        Err(e) => into_c_string(serde_json::json!({ "error": e.to_string() }).to_string()),
    }
}

/// Builds OrcaSlicer machine/process/filament JSON profiles from a JSON `SliceJobOptions`.
///
/// # Safety
/// `opts_json` must be valid for `len` readable bytes when `len > 0`.
#[no_mangle]
pub unsafe extern "C" fn rf_core_build_orca_profiles_json(
    opts_json: *const u8,
    len: usize,
) -> *mut c_char {
    let opts: SliceJobOptions = if opts_json.is_null() || len == 0 {
        SliceJobOptions::default()
    } else {
        let slice = std::slice::from_raw_parts(opts_json, len);
        match serde_json::from_slice(slice) {
            Ok(v) => v,
            Err(e) => {
                return into_c_string(serde_json::json!({ "error": e.to_string() }).to_string())
            }
        }
    };
    let out = serde_json::json!({
        "machine": opts.to_machine_profile_json(),
        "process": opts.to_process_profile_json(),
        "filament": opts.to_filament_profile_json(),
    });
    into_c_string(out.to_string())
}

/// Parses binary/ASCII STL bytes into full triangle list JSON.
///
/// # Safety
/// `bytes` must be valid for `len` readable bytes when `len > 0`.
#[no_mangle]
pub unsafe extern "C" fn rf_core_parse_stl_full_json(bytes: *const u8, len: usize) -> *mut c_char {
    if bytes.is_null() || len == 0 {
        return into_c_string(r#"{"error":"empty STL buffer"}"#.to_string());
    }
    let slice = std::slice::from_raw_parts(bytes, len);
    match parse_stl_full(slice) {
        Ok(data) => into_c_string(serde_json::to_string(&data).unwrap_or_else(|e| {
            serde_json::json!({ "error": e.to_string() }).to_string()
        })),
        Err(e) => into_c_string(serde_json::json!({ "error": e.to_string() }).to_string()),
    }
}

/// Parses G-code text into full layer-by-layer geometry JSON.
///
/// # Safety
/// `text` must be valid for `len` readable bytes when `len > 0`.
#[no_mangle]
pub unsafe extern "C" fn rf_core_parse_gcode_full_json(text: *const u8, len: usize) -> *mut c_char {
    if text.is_null() || len == 0 {
        return into_c_string(
            serde_json::to_string(&parse_gcode_full("")).unwrap_or_else(|_| "{}".to_string()),
        );
    }
    let slice = std::slice::from_raw_parts(text, len);
    let s = String::from_utf8_lossy(slice);
    into_c_string(serde_json::to_string(&parse_gcode_full(&s)).unwrap_or_else(|e| {
        serde_json::json!({ "error": e.to_string() }).to_string()
    }))
}

/// Creates a new stateful `RoamForgeRuntime` handle.
#[no_mangle]
pub extern "C" fn rf_core_runtime_new() -> *mut RoamForgeRuntime {
    Box::into_raw(Box::new(RoamForgeRuntime::new()))
}

/// Frees a `RoamForgeRuntime` handle created by `rf_core_runtime_new`.
///
/// # Safety
/// `ptr` must be null or a valid pointer returned by `rf_core_runtime_new`.
#[no_mangle]
pub unsafe extern "C" fn rf_core_runtime_free(ptr: *mut RoamForgeRuntime) {
    if !ptr.is_null() {
        drop(Box::from_raw(ptr));
    }
}

/// Returns the current runtime state snapshot as JSON.
///
/// # Safety
/// `ptr` must be a valid non-null pointer from `rf_core_runtime_new`.
#[no_mangle]
pub unsafe extern "C" fn rf_core_runtime_snapshot_json(ptr: *const RoamForgeRuntime) -> *mut c_char {
    if ptr.is_null() {
        return into_c_string(r#"{"error":"null runtime"}"#.to_string());
    }
    into_c_string((*ptr).snapshot().to_string())
}

/// Dispatches a JSON command (`{"action": "...", "payload": {...}}`) into the runtime.
///
/// # Safety
/// `ptr` must be a valid `RoamForgeRuntime` pointer; `cmd_json` valid for `len` bytes.
#[no_mangle]
pub unsafe extern "C" fn rf_core_runtime_dispatch_json(
    ptr: *mut RoamForgeRuntime,
    cmd_json: *const u8,
    len: usize,
) -> *mut c_char {
    if ptr.is_null() || cmd_json.is_null() || len == 0 {
        return into_c_string(r#"{"ok":false,"error":"invalid arguments"}"#.to_string());
    }
    let slice = std::slice::from_raw_parts(cmd_json, len);
    let cmd: serde_json::Value = match serde_json::from_slice(slice) {
        Ok(v) => v,
        Err(e) => {
            return into_c_string(serde_json::json!({ "ok": false, "error": e.to_string() }).to_string())
        }
    };
    into_c_string((*ptr).dispatch(&cmd).to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_ascii_stl_unit_cube_triangle() {
        let stl = b"solid tri\n\
            facet normal 0 0 1\n\
              outer loop\n\
                vertex 0 0 0\n\
                vertex 10 0 0\n\
                vertex 0 10 0\n\
              endloop\n\
            endfacet\n\
            endsolid tri\n";
        let sum = parse_stl_summary(stl).unwrap();
        assert!(!sum.is_binary);
        assert_eq!(sum.triangle_count, 1);
        assert_eq!(sum.size, [10.0, 10.0, 0.0]);
        assert!((sum.surface_area_cm2 - 0.5).abs() < 1e-6);
    }

    #[test]
    fn parses_binary_stl_summary() {
        let mut buf = vec![0u8; 84 + 50];
        buf[80..84].copy_from_slice(&1u32.to_le_bytes());
        let coords: [f32; 9] = [0.0, 0.0, 0.0, 20.0, 0.0, 0.0, 0.0, 20.0, 0.0];
        for (i, v) in coords.iter().enumerate() {
            let off = 84 + 12 + i * 4;
            buf[off..off + 4].copy_from_slice(&v.to_le_bytes());
        }
        let sum = parse_stl_summary(&buf).unwrap();
        assert!(sum.is_binary);
        assert_eq!(sum.triangle_count, 1);
        assert_eq!(sum.size, [20.0, 20.0, 0.0]);
    }

    #[test]
    fn analyzes_orcaslicer_gcode_header_and_moves() {
        let gcode = "\
; generated by OrcaSlicer 2.5.0-dev on 2026-12-31\n\
; total layer number: 100\n\
; max_z_height: 20.00\n\
; estimated printing time (normal mode) = 8m 5s\n\
; filament used [mm] = 1365.96\n\
; filament used [g] = 4.07\n\
M83\n\
G1 X10 Y10 E0.5\n\
G0 X20 Y20\n";
        let s = analyze_gcode(gcode);
        assert_eq!(s.layer_count, 100);
        assert!((s.max_z_mm - 20.0).abs() < 1e-6);
        assert_eq!(s.estimated_time_seconds, Some(485));
        assert_eq!(s.filament_grams, Some(4.07));
        assert_eq!(s.extrude_moves, 1);
        assert_eq!(s.travel_moves, 1);
        assert_eq!(s.generator.as_deref(), Some("OrcaSlicer 2.5.0-dev on 2026-12-31"));
    }

    #[test]
    fn parses_flashforge_m105_and_m27() {
        let (nozzle, bed) = flashforge_tcp::parse_m105("CMD M105 Received.\r\nT0:209.4 /210 B:59.8 /60\r\nok\r\n");
        let n = nozzle.unwrap();
        let b = bed.unwrap();
        assert!((n.current - 209.4).abs() < 1e-6);
        assert!((n.target - 210.0).abs() < 1e-6);
        assert!((b.current - 59.8).abs() < 1e-6);
        assert!((b.target - 60.0).abs() < 1e-6);

        let pct = flashforge_tcp::parse_m27_progress("SD printing byte 50/200\r\nok\r\n").unwrap();
        assert!((pct - 25.0).abs() < 1e-6);

        assert_eq!(
            moonraker::set_nozzle_gcode(210.0),
            "SET_HEATER_TEMPERATURE HEATER=extruder TARGET=210.0"
        );
        assert_eq!(moonraker::print_action_path("pause"), Some("/printer/print/pause"));
    }

    #[test]
    fn builds_valid_orca_profiles_and_mcp_registry() {
        let opts = SliceJobOptions::default();
        let m = opts.to_machine_profile_json();
        assert_eq!(m["type"], "machine");
        assert_eq!(m["gcode_flavor"], "klipper");
        let p = opts.to_process_profile_json();
        assert_eq!(p["sparse_infill_density"], "15%");
        let f = opts.to_filament_profile_json();
        assert_eq!(f["nozzle_temperature"][0], "210");
        assert_eq!(mcp_tools().len(), 18);
    }

    #[test]
    fn hybrid_pq_encrypt_decrypt_roundtrip_and_tamper_detection() {
        let kp = HybridPqKeypair::generate();
        let mut store = AppDataStore::default();
        store.upsert_temp_preset(TempPreset {
            id: "pla".into(),
            name: "PLA Standard".into(),
            nozzle_c: 210.0,
            bed_c: 60.0,
        });
        let raw = store.to_json().unwrap();
        let env = encrypt_hybrid(&kp.public_key(), raw.as_bytes()).unwrap();
        assert_eq!(env.alg, HYBRID_PQ_ALG);

        let dec = decrypt_hybrid(&kp, &env).unwrap();
        let restored = AppDataStore::from_json(std::str::from_utf8(&dec).unwrap()).unwrap();
        assert_eq!(restored.temp_presets, store.temp_presets);

        // Tampering with ciphertext must fail authenticated decryption.
        let mut bad = env;
        bad.ciphertext_b64 = "AAAA".into();
        assert!(decrypt_hybrid(&kp, &bad).is_err());
    }

    #[test]
    fn runtime_dispatch_and_full_geometry_parsers() {
        let mut rt = RoamForgeRuntime::new();
        let res = rt.dispatch(&serde_json::json!({
            "action": "upsert_printer",
            "payload": {
                "id": "ad5m",
                "name": "AD5M Pro",
                "kind": "flash_forge_lan",
                "host": "192.0.2.10",
                "port": 8899
            }
        }));
        assert_eq!(res["ok"], true);
        assert_eq!(rt.active_printer_id.as_deref(), Some("ad5m"));

        let gcode = ";LAYER_CHANGE\nM83\nG1 X10 Y10 Z0.2 E0.4\n;LAYER_CHANGE\nG1 X10 Y20 Z0.4 E0.4\n";
        let tp = parse_gcode_full(gcode);
        assert_eq!(tp.layers.len(), 2);
        assert_eq!(tp.layers[0].moves.len(), 1);
    }
}
