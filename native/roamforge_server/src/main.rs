use axum::{
    body::Bytes,
    extract::Multipart,
    http::{header, HeaderMap, StatusCode},
    response::{IntoResponse, Response},
    routing::{get, post},
    Json, Router,
};
use base64::Engine as _;
use roamforge_core::{
    analyze_gcode, decrypt_hybrid, encrypt_hybrid, flashforge_tcp, mcp_tools, moonraker,
    parse_stl_summary, roamforge_core_version, AppDataStore, GcodeScript, HybridPqEnvelope,
    HybridPqKeypair, McpToolDef, SliceJobOptions, SpoolRecord, TempPreset,
};
use serde_json::{json, Value};
use std::collections::HashSet;
use std::net::SocketAddr;
use std::path::Path;
use std::sync::{Mutex, OnceLock};
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::TcpStream;
use tower_http::services::ServeDir;

fn env_first(keys: &[&str]) -> Option<String> {
    for k in keys {
        if let Ok(v) = std::env::var(k) {
            let trimmed = v.trim().to_string();
            if !trimmed.is_empty() {
                return Some(trimmed);
            }
        }
    }
    None
}

fn orca_cli_path() -> Option<String> {
    env_first(&["ORCA_CLI_PATH", "ORCA_SLICER_BIN"])
}

fn moonraker_base_url(args: &Value) -> Option<String> {
    args.get("moonraker_url")
        .or_else(|| args.get("printer_url"))
        .and_then(|v| v.as_str())
        .map(|s| s.trim().trim_end_matches('/').to_string())
        .filter(|s| !s.is_empty())
        .or_else(|| env_first(&["MOONRAKER_URL", "PRINTER_URL"]).map(|s| s.trim_end_matches('/').to_string()))
}

fn slice_timeout() -> Duration {
    let secs = env_first(&["SLICE_TIMEOUT_SEC"])
        .and_then(|v| v.parse::<u64>().ok())
        .unwrap_or(180);
    Duration::from_secs(secs.max(5))
}

fn use_xvfb() -> bool {
    matches!(
        env_first(&["USE_XVFB"]).as_deref(),
        Some("1") | Some("true") | Some("TRUE") | Some("yes")
    )
}

fn mcp_enabled() -> bool {
    !matches!(
        env_first(&["ENABLE_MCP"]).as_deref(),
        Some("0") | Some("false") | Some("FALSE") | Some("no")
    )
}

fn enabled_mcp_tools() -> Vec<McpToolDef> {
    let all = mcp_tools();
    match env_first(&["MCP_TOOLS"]) {
        None => all,
        Some(raw) => {
            let allow: HashSet<String> = raw
                .split(',')
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty())
                .collect();
            if allow.is_empty() {
                all
            } else {
                all.into_iter().filter(|t| allow.contains(t.name)).collect()
            }
        }
    }
}

fn check_auth(headers: &HeaderMap) -> Result<(), Response> {
    let Some(expected) = env_first(&["ROAMFORGE_API_KEY"]) else {
        return Ok(());
    };
    let x_key = headers
        .get("x-api-key")
        .and_then(|v| v.to_str().ok())
        .map(str::trim);
    let bearer = headers
        .get(header::AUTHORIZATION)
        .and_then(|v| v.to_str().ok())
        .and_then(|s| s.strip_prefix("Bearer ").or_else(|| s.strip_prefix("bearer ")))
        .map(str::trim);

    if x_key == Some(expected.as_str()) || bearer == Some(expected.as_str()) {
        Ok(())
    } else {
        Err((
            StatusCode::UNAUTHORIZED,
            Json(json!({ "error": "Unauthorized" })),
        )
            .into_response())
    }
}

async fn health() -> impl IntoResponse {
    Json(json!({
        "status": "ok",
        "service": "roamforge_server",
        "core_version": roamforge_core_version(),
        "mcp_enabled": mcp_enabled(),
        "mcp_tools": enabled_mcp_tools().len(),
        "orca_configured": orca_cli_path().map(|p| Path::new(&p).is_file()).unwrap_or(false),
    }))
}

async fn list_mcp_tools() -> impl IntoResponse {
    let enabled = mcp_enabled();
    let tools = if enabled { enabled_mcp_tools() } else { Vec::new() };
    Json(json!({ "enabled": enabled, "tools": tools }))
}

async fn inspect_stl(body: Bytes) -> impl IntoResponse {
    match parse_stl_summary(&body) {
        Ok(sum) => (StatusCode::OK, Json(serde_json::to_value(sum).unwrap())),
        Err(err) => (
            StatusCode::BAD_REQUEST,
            Json(json!({ "error": err.to_string() })),
        ),
    }
}

async fn inspect_gcode(body: Bytes) -> impl IntoResponse {
    let text = String::from_utf8_lossy(&body);
    Json(analyze_gcode(&text))
}

async fn build_orca_profiles(Json(opts): Json<SliceJobOptions>) -> impl IntoResponse {
    Json(json!({
        "machine": opts.to_machine_profile_json(),
        "process": opts.to_process_profile_json(),
        "filament": opts.to_filament_profile_json(),
    }))
}

fn native_slicer_lib_path() -> Option<String> {
    env_first(&["NATIVE_SLICER_LIB", "NATIVE_SLIC3R_LIB"])
}

type RfSliceStlFn = unsafe extern "C" fn(
    stl_path: *const std::ffi::c_char,
    out_gcode_path: *const std::ffi::c_char,
    config_json_paths: *const *const std::ffi::c_char,
    config_count: std::ffi::c_int,
    plate_width: f64,
    plate_depth: f64,
    resources_dir: *const std::ffi::c_char,
    err_buf: *mut std::ffi::c_char,
    err_buf_len: std::ffi::c_int,
) -> std::ffi::c_int;

fn try_native_slice_ffi(
    lib_path: &str,
    stl_path: &Path,
    out_gcode_path: &Path,
    config_paths: &[&Path],
    plate_width: f64,
    plate_depth: f64,
) -> Result<String, String> {
    use std::ffi::CString;

    let stl_c = CString::new(stl_path.to_string_lossy().as_bytes()).map_err(|e| e.to_string())?;
    let out_c =
        CString::new(out_gcode_path.to_string_lossy().as_bytes()).map_err(|e| e.to_string())?;
    let cfg_cs: Vec<CString> = config_paths
        .iter()
        .map(|p| CString::new(p.to_string_lossy().as_bytes()).map_err(|e| e.to_string()))
        .collect::<Result<Vec<_>, _>>()?;
    let cfg_ptrs: Vec<*const std::ffi::c_char> = cfg_cs.iter().map(|c| c.as_ptr()).collect();
    let res_c = CString::new("").unwrap();
    let mut err_buf = vec![0u8; 1024];

    let rc = unsafe {
        #[cfg(target_os = "windows")]
        let lib = libloading::os::windows::Library::load_with_flags(lib_path, 0x0000_1100)
            .map(libloading::Library::from)
            .map_err(|e| e.to_string())?;
        #[cfg(not(target_os = "windows"))]
        let lib = libloading::Library::new(lib_path).map_err(|e| e.to_string())?;
        let slice_fn: libloading::Symbol<RfSliceStlFn> =
            lib.get(b"rf_slice_stl\0").map_err(|e| e.to_string())?;
        slice_fn(
            stl_c.as_ptr(),
            out_c.as_ptr(),
            cfg_ptrs.as_ptr(),
            cfg_ptrs.len() as std::ffi::c_int,
            plate_width,
            plate_depth,
            res_c.as_ptr(),
            err_buf.as_mut_ptr() as *mut std::ffi::c_char,
            err_buf.len() as std::ffi::c_int,
        )
    };
    if rc != 0 {
        let msg = String::from_utf8_lossy(
            &err_buf[..err_buf.iter().position(|&b| b == 0).unwrap_or(err_buf.len())],
        )
        .to_string();
        return Err(format!("rf_slice_stl returned {rc}: {msg}"));
    }
    std::fs::read_to_string(out_gcode_path).map_err(|e| e.to_string())
}

async fn run_orca_slice(
    filename: &str,
    stl_bytes: &[u8],
    options: &SliceJobOptions,
) -> Result<(Value, Value, String), (StatusCode, Value)> {
    let summary = parse_stl_summary(stl_bytes)
        .map_err(|e| (StatusCode::BAD_REQUEST, json!({ "error": e.to_string() })))?;

    let native_lib = native_slicer_lib_path().filter(|p| Path::new(p).is_file());
    let orca_bin = orca_cli_path().unwrap_or_default();
    if native_lib.is_none() && (orca_bin.is_empty() || !Path::new(&orca_bin).is_file()) {
        return Err((
            StatusCode::NOT_IMPLEMENTED,
            json!({
                "error": "Neither NATIVE_SLICER_LIB nor ORCA_CLI_PATH / ORCA_SLICER_BIN is configured on this server.",
                "filename": filename,
                "stl_summary": summary,
                "profiles": {
                    "machine": options.to_machine_profile_json(),
                    "process": options.to_process_profile_json(),
                    "filament": options.to_filament_profile_json()
                }
            }),
        ));
    }

    let tmp_dir = std::env::temp_dir().join(format!(
        "rf_slice_{}",
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos()
    ));
    std::fs::create_dir_all(&tmp_dir).map_err(|e| {
        (
            StatusCode::INTERNAL_SERVER_ERROR,
            json!({ "error": format!("Failed to create temp dir: {e}") }),
        )
    })?;

    let safe_name = filename.replace(['/', '\\', ':', '*', '?', '"', '<', '>', '|'], "_");
    let stl_path = tmp_dir.join(&safe_name);
    let out_dir = tmp_dir.join("out");
    let _ = std::fs::create_dir_all(&out_dir);
    let machine_path = tmp_dir.join("machine.json");
    let process_path = tmp_dir.join("process.json");
    let filament_path = tmp_dir.join("filament.json");

    let write_res = std::fs::write(&stl_path, stl_bytes)
        .and_then(|_| {
            std::fs::write(
                &machine_path,
                serde_json::to_vec(&options.to_machine_profile_json()).unwrap(),
            )
        })
        .and_then(|_| {
            std::fs::write(
                &process_path,
                serde_json::to_vec(&options.to_process_profile_json()).unwrap(),
            )
        })
        .and_then(|_| {
            std::fs::write(
                &filament_path,
                serde_json::to_vec(&options.to_filament_profile_json()).unwrap(),
            )
        });

    if let Err(e) = write_res {
        let _ = std::fs::remove_dir_all(&tmp_dir);
        return Err((
            StatusCode::INTERNAL_SERVER_ERROR,
            json!({ "error": format!("Failed to write slice inputs: {e}") }),
        ));
    }

    // Prefer direct in-process libslic3r FFI (roamforge_slicer.dll / .so) when configured.
    if let Some(lib_path) = native_lib {
        let out_gcode = out_dir.join("output.gcode");
        let cfg_paths = [machine_path.as_path(), process_path.as_path(), filament_path.as_path()];
        let ffi_res = try_native_slice_ffi(
            &lib_path,
            &stl_path,
            &out_gcode,
            &cfg_paths,
            options.plate_width,
            options.plate_depth,
        );
        let _ = std::fs::remove_dir_all(&tmp_dir);
        return match ffi_res {
            Ok(gcode_text) => {
                let gcode_sum = analyze_gcode(&gcode_text);
                Ok((
                    serde_json::to_value(summary).unwrap(),
                    serde_json::to_value(gcode_sum).unwrap(),
                    gcode_text,
                ))
            }
            Err(e) => Err((
                StatusCode::INTERNAL_SERVER_ERROR,
                json!({ "error": e }),
            )),
        };
    }

    let settings_arg = format!("{};{}", machine_path.display(), process_path.display());
    let mut cmd = if use_xvfb() {
        let mut c = tokio::process::Command::new("xvfb-run");
        c.arg("-a").arg(&orca_bin);
        c
    } else {
        tokio::process::Command::new(&orca_bin)
    };
    cmd.arg("--slice")
        .arg("0")
        .arg("--load-settings")
        .arg(&settings_arg)
        .arg("--load-filaments")
        .arg(&filament_path)
        .arg("--outputdir")
        .arg(&out_dir)
        .arg(&stl_path);

    let output = tokio::time::timeout(slice_timeout(), cmd.output()).await;
    let res = match output {
        Ok(Ok(out)) if out.status.success() => {
            let gcode_file = std::fs::read_dir(&out_dir).ok().and_then(|rd| {
                rd.filter_map(Result::ok)
                    .map(|e| e.path())
                    .find(|p| p.extension().and_then(|e| e.to_str()) == Some("gcode"))
            });
            match gcode_file.and_then(|p| std::fs::read_to_string(&p).ok()) {
                Some(gcode_text) => {
                    let gcode_sum = analyze_gcode(&gcode_text);
                    Ok((
                        serde_json::to_value(summary).unwrap(),
                        serde_json::to_value(gcode_sum).unwrap(),
                        gcode_text,
                    ))
                }
                None => Err((
                    StatusCode::INTERNAL_SERVER_ERROR,
                    json!({
                        "error": "Slicer exited 0 but produced no .gcode file.",
                        "stderr": String::from_utf8_lossy(&out.stderr).to_string()
                    }),
                )),
            }
        }
        Ok(Ok(out)) => Err((
            StatusCode::INTERNAL_SERVER_ERROR,
            json!({
                "error": format!("Slicer exited with status {}", out.status),
                "stdout": String::from_utf8_lossy(&out.stdout).to_string(),
                "stderr": String::from_utf8_lossy(&out.stderr).to_string(),
            }),
        )),
        Ok(Err(e)) => Err((
            StatusCode::INTERNAL_SERVER_ERROR,
            json!({ "error": format!("Failed to spawn slicer: {e}") }),
        )),
        Err(_) => Err((
            StatusCode::GATEWAY_TIMEOUT,
            json!({ "error": format!("Slicer timed out after {}s", slice_timeout().as_secs()) }),
        )),
    };

    let _ = std::fs::remove_dir_all(&tmp_dir);
    res
}

async fn slice_endpoint(headers: HeaderMap, mut mp: Multipart) -> Response {
    if let Err(r) = check_auth(&headers) {
        return r;
    }
    let mut filename = "model.stl".to_string();
    let mut stl_bytes: Vec<u8> = Vec::new();
    let mut options = SliceJobOptions::default();

    while let Ok(Some(field)) = mp.next_field().await {
        match field.name().unwrap_or("") {
            "file" => {
                if let Some(f) = field.file_name() {
                    if !f.is_empty() {
                        filename = f.to_string();
                    }
                }
                stl_bytes = field.bytes().await.unwrap_or_default().to_vec();
            }
            "options" => {
                if let Ok(txt) = field.text().await {
                    if let Ok(parsed) = serde_json::from_str::<SliceJobOptions>(&txt) {
                        options = parsed;
                    }
                }
            }
            _ => {}
        }
    }

    match run_orca_slice(&filename, &stl_bytes, &options).await {
        Ok((stl_summary, gcode_summary, gcode)) => (
            StatusCode::OK,
            Json(json!({
                "status": "ok",
                "filename": filename,
                "stl_summary": stl_summary,
                "gcode_summary": gcode_summary,
                "gcode": gcode,
            })),
        )
            .into_response(),
        Err((status, body)) => (status, Json(body)).into_response(),
    }
}

fn validate_printer_host(host: &str, port: u16) -> Result<(String, u16), (StatusCode, Json<Value>)> {
    let clean = host.trim();
    if clean.is_empty() || clean.contains("://") || clean.contains('/') || clean.contains(' ') {
        return Err((
            StatusCode::BAD_REQUEST,
            Json(json!({ "error": "Invalid printer host" })),
        ));
    }
    if port == 0 {
        return Err((
            StatusCode::BAD_REQUEST,
            Json(json!({ "error": "Invalid printer port" })),
        ));
    }
    Ok((clean.to_string(), port))
}

async fn upload_flashforge_gcode_raw(
    host: &str,
    port: u16,
    serial_number: &str,
    check_code: &str,
    print_now: &str,
    filename: &str,
    file_bytes: &[u8],
) -> Result<(StatusCode, Bytes), (StatusCode, String)> {
    let boundary = format!("----RoamForgeBoundary{:x}", file_bytes.len() ^ 0x5f3759df);
    let mut body = Vec::with_capacity(file_bytes.len() + 256);
    body.extend_from_slice(
        format!(
            "--{boundary}\r\nContent-Disposition: form-data; name=\"gcodeFile\"; filename=\"{filename}\"\r\nContent-Type: application/octet-stream\r\n\r\n"
        )
        .as_bytes(),
    );
    body.extend_from_slice(file_bytes);
    body.extend_from_slice(format!("\r\n--{boundary}--\r\n").as_bytes());

    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(30))
        .build()
        .map_err(|e| (StatusCode::INTERNAL_SERVER_ERROR, e.to_string()))?;

    let url = format!("http://{host}:{port}/uploadGcode");
    let resp = client
        .post(&url)
        .header(
            header::CONTENT_TYPE,
            format!("multipart/form-data; boundary={boundary}"),
        )
        .header("serialNumber", serial_number)
        .header("checkCode", check_code)
        .header("printNow", print_now)
        .body(body)
        .send()
        .await
        .map_err(|e| (StatusCode::BAD_GATEWAY, e.to_string()))?;

    let status = StatusCode::from_u16(resp.status().as_u16()).unwrap_or(StatusCode::OK);
    let bytes = resp.bytes().await.unwrap_or_default();
    Ok((status, bytes))
}

async fn upload_moonraker_gcode(
    base: &str,
    filename: &str,
    gcode_bytes: &[u8],
    print_now: bool,
) -> Result<Value, String> {
    let boundary = format!("----RoamForgeMR{:x}", gcode_bytes.len() ^ 0x12345678);
    let mut body = Vec::with_capacity(gcode_bytes.len() + 512);
    body.extend_from_slice(
        format!(
            "--{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{filename}\"\r\nContent-Type: application/octet-stream\r\n\r\n"
        )
        .as_bytes(),
    );
    body.extend_from_slice(gcode_bytes);
    if print_now {
        body.extend_from_slice(
            format!(
                "\r\n--{boundary}\r\nContent-Disposition: form-data; name=\"print\"\r\n\r\ntrue"
            )
            .as_bytes(),
        );
    }
    body.extend_from_slice(format!("\r\n--{boundary}--\r\n").as_bytes());

    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(30))
        .build()
        .map_err(|e| e.to_string())?;
    let resp = client
        .post(format!("{base}/server/files/upload"))
        .header(
            header::CONTENT_TYPE,
            format!("multipart/form-data; boundary={boundary}"),
        )
        .body(body)
        .send()
        .await
        .map_err(|e| e.to_string())?;
    let status = resp.status().as_u16();
    let txt = resp.text().await.unwrap_or_default();
    Ok(json!({ "status": status, "response": txt }))
}

async fn proxy_flashforge_http(headers: HeaderMap, Json(payload): Json<Value>) -> Response {
    if let Err(r) = check_auth(&headers) {
        return r;
    }
    let raw_host = payload.get("host").and_then(|v| v.as_str()).unwrap_or("");
    let raw_port = payload.get("port").and_then(|v| v.as_u64()).unwrap_or(8898) as u16;
    let (host, port) = match validate_printer_host(raw_host, raw_port) {
        Ok(v) => v,
        Err(e) => return e.into_response(),
    };
    let path = payload
        .get("path")
        .and_then(|v| v.as_str())
        .unwrap_or("/detail")
        .trim();
    if !path.starts_with('/') || path.contains("://") || path.contains("..") {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "error": "Invalid printer API path" })),
        )
            .into_response();
    }
    let body = payload.get("body").cloned().unwrap_or_else(|| json!({}));
    let url = format!("http://{host}:{port}{path}");
    let client = match reqwest::Client::builder()
        .timeout(Duration::from_secs(6))
        .build()
    {
        Ok(c) => c,
        Err(e) => {
            return (
                StatusCode::INTERNAL_SERVER_ERROR,
                Json(json!({ "error": e.to_string() })),
            )
                .into_response()
        }
    };
    match client.post(&url).json(&body).send().await {
        Ok(resp) => {
            let status = StatusCode::from_u16(resp.status().as_u16()).unwrap_or(StatusCode::OK);
            let ct = resp
                .headers()
                .get(header::CONTENT_TYPE)
                .and_then(|v| v.to_str().ok())
                .unwrap_or("application/json")
                .to_string();
            let bytes = resp.bytes().await.unwrap_or_default();
            (status, [(header::CONTENT_TYPE, ct)], bytes).into_response()
        }
        Err(e) => (
            StatusCode::BAD_GATEWAY,
            Json(json!({ "error": e.to_string() })),
        )
            .into_response(),
    }
}

async fn send_ff_tcp(host: &str, port: u16, command: &str) -> Result<String, String> {
    let addr = format!("{host}:{port}");
    let mut stream = tokio::time::timeout(Duration::from_secs(5), TcpStream::connect(&addr))
        .await
        .map_err(|_| "TCP connect timed out".to_string())?
        .map_err(|e| e.to_string())?;
    let line = if command.ends_with("\r\n") {
        command.to_string()
    } else {
        format!("{command}\r\n")
    };
    stream
        .write_all(line.as_bytes())
        .await
        .map_err(|e| e.to_string())?;

    let mut out = Vec::new();
    let mut buf = [0u8; 4096];
    loop {
        match tokio::time::timeout(Duration::from_secs(5), stream.read(&mut buf)).await {
            Ok(Ok(0)) => break,
            Ok(Ok(n)) => {
                out.extend_from_slice(&buf[..n]);
                let lower = String::from_utf8_lossy(&buf[..n]).to_lowercase();
                if lower.contains("ok") {
                    break;
                }
            }
            _ => break,
        }
    }
    Ok(String::from_utf8_lossy(&out).trim().to_string())
}

async fn proxy_flashforge_tcp(headers: HeaderMap, Json(payload): Json<Value>) -> Response {
    if let Err(r) = check_auth(&headers) {
        return r;
    }
    let raw_host = payload.get("host").and_then(|v| v.as_str()).unwrap_or("");
    let raw_port = payload.get("port").and_then(|v| v.as_u64()).unwrap_or(8899) as u16;
    let (host, port) = match validate_printer_host(raw_host, raw_port) {
        Ok(v) => v,
        Err(e) => return e.into_response(),
    };
    let command = payload
        .get("command")
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .trim();
    if command.is_empty() {
        return (
            StatusCode::BAD_REQUEST,
            Json(json!({ "error": "Command is required" })),
        )
            .into_response();
    }
    match send_ff_tcp(&host, port, command).await {
        Ok(response) => (StatusCode::OK, Json(json!({ "response": response }))).into_response(),
        Err(error) => (StatusCode::BAD_GATEWAY, Json(json!({ "error": error }))).into_response(),
    }
}

async fn proxy_flashforge_upload(headers: HeaderMap, mut mp: Multipart) -> Response {
    if let Err(r) = check_auth(&headers) {
        return r;
    }
    let mut host = String::new();
    let mut port: u16 = 8898;
    let mut serial_number = String::new();
    let mut check_code = String::new();
    let mut print_now = "false".to_string();
    let mut filename = "print.gcode".to_string();
    let mut file_bytes: Vec<u8> = Vec::new();

    while let Ok(Some(field)) = mp.next_field().await {
        let name = field.name().unwrap_or("").to_string();
        match name.as_str() {
            "host" => host = field.text().await.unwrap_or_default(),
            "port" => port = field.text().await.unwrap_or_default().parse().unwrap_or(8898),
            "serial_number" => serial_number = field.text().await.unwrap_or_default(),
            "check_code" => check_code = field.text().await.unwrap_or_default(),
            "print_now" => print_now = field.text().await.unwrap_or_else(|_| "false".into()),
            "file" => {
                if let Some(fnm) = field.file_name() {
                    if !fnm.is_empty() {
                        filename = fnm.to_string();
                    }
                }
                file_bytes = field.bytes().await.unwrap_or_default().to_vec();
            }
            _ => {}
        }
    }

    let (clean_host, clean_port) = match validate_printer_host(&host, port) {
        Ok(v) => v,
        Err(e) => return e.into_response(),
    };

    match upload_flashforge_gcode_raw(
        &clean_host,
        clean_port,
        &serial_number,
        &check_code,
        &print_now,
        &filename,
        &file_bytes,
    )
    .await
    {
        Ok((status, bytes)) => (status, bytes).into_response(),
        Err((status, error)) => (status, Json(json!({ "error": error }))).into_response(),
    }
}

static STORE_LOCK: OnceLock<Mutex<()>> = OnceLock::new();

fn state_paths() -> (String, String) {
    let state = env_first(&["STATE_FILE"]).unwrap_or_else(|| "roamforge_state.enc.json".into());
    let key = env_first(&["STATE_KEY_FILE"]).unwrap_or_else(|| "roamforge_state.key.json".into());
    (state, key)
}

fn load_or_create_keypair(key_path: &str) -> Result<HybridPqKeypair, String> {
    if Path::new(key_path).is_file() {
        let raw = std::fs::read_to_string(key_path).map_err(|e| e.to_string())?;
        return serde_json::from_str(&raw).map_err(|e| e.to_string());
    }
    let kp = HybridPqKeypair::generate();
    let json = serde_json::to_string_pretty(&kp).map_err(|e| e.to_string())?;
    std::fs::write(key_path, json).map_err(|e| e.to_string())?;
    Ok(kp)
}

fn load_encrypted_store() -> Result<(AppDataStore, HybridPqKeypair, String), String> {
    let (state_path, key_path) = state_paths();
    let kp = load_or_create_keypair(&key_path)?;
    if !Path::new(&state_path).is_file() {
        return Ok((AppDataStore::default(), kp, state_path));
    }
    let raw = std::fs::read_to_string(&state_path).map_err(|e| e.to_string())?;
    let env: HybridPqEnvelope = serde_json::from_str(&raw).map_err(|e| e.to_string())?;
    let plain = decrypt_hybrid(&kp, &env).map_err(|e| e.to_string())?;
    let txt = String::from_utf8(plain).map_err(|e| e.to_string())?;
    let store = AppDataStore::from_json(&txt).map_err(|e| e.to_string())?;
    Ok((store, kp, state_path))
}

fn save_encrypted_store(
    store: &AppDataStore,
    kp: &HybridPqKeypair,
    state_path: &str,
) -> Result<(), String> {
    let json = store.to_json().map_err(|e| e.to_string())?;
    let env = encrypt_hybrid(&kp.public_key(), json.as_bytes()).map_err(|e| e.to_string())?;
    let out = serde_json::to_string_pretty(&env).map_err(|e| e.to_string())?;
    if let Some(parent) = Path::new(state_path).parent() {
        if !parent.as_os_str().is_empty() {
            let _ = std::fs::create_dir_all(parent);
        }
    }
    std::fs::write(state_path, out).map_err(|e| e.to_string())
}

async fn get_state(headers: HeaderMap) -> Response {
    if let Err(r) = check_auth(&headers) {
        return r;
    }
    let val = with_store(|store| (false, serde_json::to_value(store).unwrap_or_else(|_| json!({}))));
    Json(val).into_response()
}

async fn put_state(headers: HeaderMap, body: Bytes) -> Response {
    if let Err(r) = check_auth(&headers) {
        return r;
    }
    let txt = match std::str::from_utf8(&body) {
        Ok(s) => s,
        Err(_) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "error": "Request body must be valid UTF-8 JSON" })),
            )
                .into_response();
        }
    };
    let incoming = match AppDataStore::from_json(txt) {
        Ok(s) => s,
        Err(e) => {
            return (
                StatusCode::BAD_REQUEST,
                Json(json!({ "error": format!("Invalid AppDataStore JSON: {e}") })),
            )
                .into_response();
        }
    };
    let val = with_store(|store| {
        *store = incoming.clone();
        (true, json!({ "ok": true, "encryption": "X25519+ML-KEM-768+AES-256-GCM" }))
    });
    Json(val).into_response()
}

fn with_store<F>(mut f: F) -> Value
where
    F: FnMut(&mut AppDataStore) -> (bool, Value),
{
    let _guard = STORE_LOCK
        .get_or_init(|| Mutex::new(()))
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    let (mut store, kp, state_path) = match load_encrypted_store() {
        Ok(v) => v,
        Err(e) => return json!({ "status": "error", "error": e }),
    };
    let (dirty, resp) = f(&mut store);
    if dirty {
        if let Err(e) = save_encrypted_store(&store, &kp, &state_path) {
            return json!({ "status": "error", "error": e });
        }
    }
    resp
}

async fn execute_mcp_tool(name: &str, args: &Value) -> Value {
    match name {
        "manage_temp_presets" => {
            let action = args.get("action").and_then(|v| v.as_str()).unwrap_or("list");
            return with_store(|store| match action {
                "upsert" => {
                    let id = args.get("id").and_then(|v| v.as_str()).unwrap_or("").trim();
                    let pname = args.get("name").and_then(|v| v.as_str()).unwrap_or(id);
                    if id.is_empty() {
                        return (false, json!({ "status": "error", "error": "id is required" }));
                    }
                    store.upsert_temp_preset(TempPreset {
                        id: id.to_string(),
                        name: pname.to_string(),
                        nozzle_c: args.get("nozzle_c").and_then(|v| v.as_f64()).unwrap_or(210.0),
                        bed_c: args.get("bed_c").and_then(|v| v.as_f64()).unwrap_or(60.0),
                    });
                    (true, json!({ "status": "ok", "encrypted": roamforge_core::HYBRID_PQ_ALG, "temp_presets": store.temp_presets }))
                }
                "delete" => {
                    let id = args.get("id").and_then(|v| v.as_str()).unwrap_or("");
                    let removed = store.delete_temp_preset(id);
                    (removed, json!({ "status": "ok", "removed": removed, "temp_presets": store.temp_presets }))
                }
                _ => (false, json!({ "status": "ok", "encrypted": roamforge_core::HYBRID_PQ_ALG, "temp_presets": store.temp_presets })),
            });
        }
        "manage_gcode_scripts" => {
            let action = args.get("action").and_then(|v| v.as_str()).unwrap_or("list");
            return with_store(|store| match action {
                "upsert" => {
                    let id = args.get("id").and_then(|v| v.as_str()).unwrap_or("").trim();
                    if id.is_empty() {
                        return (false, json!({ "status": "error", "error": "id is required" }));
                    }
                    store.upsert_gcode_script(GcodeScript {
                        id: id.to_string(),
                        name: args.get("name").and_then(|v| v.as_str()).unwrap_or(id).to_string(),
                        script: args.get("script").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                        description: args.get("description").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                    });
                    (true, json!({ "status": "ok", "encrypted": roamforge_core::HYBRID_PQ_ALG, "gcode_scripts": store.gcode_scripts }))
                }
                "delete" => {
                    let id = args.get("id").and_then(|v| v.as_str()).unwrap_or("");
                    let removed = store.delete_gcode_script(id);
                    (removed, json!({ "status": "ok", "removed": removed, "gcode_scripts": store.gcode_scripts }))
                }
                _ => (false, json!({ "status": "ok", "encrypted": roamforge_core::HYBRID_PQ_ALG, "gcode_scripts": store.gcode_scripts })),
            });
        }
        "manage_spools" => {
            let action = args.get("action").and_then(|v| v.as_str()).unwrap_or("list");
            return with_store(|store| match action {
                "upsert" => {
                    let id = args.get("id").and_then(|v| v.as_str()).unwrap_or("").trim();
                    if id.is_empty() {
                        return (false, json!({ "status": "error", "error": "id is required" }));
                    }
                    store.upsert_spool(SpoolRecord {
                        id: id.to_string(),
                        brand: args.get("brand").and_then(|v| v.as_str()).unwrap_or("").to_string(),
                        material: args.get("material").and_then(|v| v.as_str()).unwrap_or("PLA").to_string(),
                        color_hex: args.get("color_hex").and_then(|v| v.as_str()).unwrap_or("#3B82F6").to_string(),
                        total_grams: args.get("total_grams").and_then(|v| v.as_f64()).unwrap_or(1000.0),
                        remaining_grams: args.get("remaining_grams").and_then(|v| v.as_f64()).unwrap_or(1000.0),
                        nozzle_temp_c: args.get("nozzle_temp_c").and_then(|v| v.as_f64()),
                        bed_temp_c: args.get("bed_temp_c").and_then(|v| v.as_f64()),
                    });
                    (true, json!({ "status": "ok", "encrypted": roamforge_core::HYBRID_PQ_ALG, "spools": store.spools }))
                }
                "delete" => {
                    let id = args.get("id").and_then(|v| v.as_str()).unwrap_or("");
                    let removed = store.delete_spool(id);
                    (removed, json!({ "status": "ok", "removed": removed, "spools": store.spools }))
                }
                _ => (false, json!({ "status": "ok", "encrypted": roamforge_core::HYBRID_PQ_ALG, "spools": store.spools })),
            });
        }
        "get_print_history" => {
            let limit = args.get("limit").and_then(|v| v.as_u64()).unwrap_or(50) as usize;
            return with_store(|store| {
                let items: Vec<_> = store.print_history.iter().rev().take(limit).cloned().collect();
                (false, json!({ "status": "ok", "history": items }))
            });
        }
        "get_temp_history" => {
            let limit = args.get("limit").and_then(|v| v.as_u64()).unwrap_or(120) as usize;
            return with_store(|store| {
                let items: Vec<_> = store.temp_history.iter().rev().take(limit).cloned().collect();
                (false, json!({ "status": "ok", "samples": items }))
            });
        }
        "search_market_models" => {
            let q = args.get("query").and_then(|v| v.as_str()).unwrap_or("").trim();
            let limit = args.get("limit").and_then(|v| v.as_u64()).unwrap_or(10).min(25);
            let gql = json!({
                "query": "query($q: String!, $limit: Int!) { searchPrints2(query: $q, limit: $limit) { items { id name slug ratingAvg likesCount image { filePath } } } }",
                "variables": { "q": q, "limit": limit }
            });
            let live_results = reqwest::Client::builder()
                .timeout(Duration::from_secs(8))
                .build()
                .ok()
                .map(|c| {
                    c.post("https://api.printables.com/graphql/")
                        .header("Content-Type", "application/json")
                        .json(&gql)
                        .send()
                });
            if let Some(fut) = live_results {
                if let Ok(resp) = fut.await {
                    if resp.status().is_success() {
                        if let Ok(v) = resp.json::<Value>().await {
                            if let Some(items) = v
                                .get("data")
                                .and_then(|d| d.get("searchPrints2"))
                                .and_then(|s| s.get("items"))
                                .and_then(|i| i.as_array())
                            {
                                let models: Vec<Value> = items
                                    .iter()
                                    .map(|m| {
                                        let id = m.get("id").and_then(|x| x.as_str()).unwrap_or("");
                                        let slug = m.get("slug").and_then(|x| x.as_str()).unwrap_or("");
                                        json!({
                                            "id": id,
                                            "name": m.get("name").cloned().unwrap_or(Value::Null),
                                            "url": format!("https://www.printables.com/model/{id}-{slug}"),
                                            "likes": m.get("likesCount").cloned().unwrap_or(Value::Null),
                                            "rating": m.get("ratingAvg").cloned().unwrap_or(Value::Null),
                                            "source": "printables"
                                        })
                                    })
                                    .collect();
                                return json!({
                                    "status": "ok",
                                    "query": q,
                                    "source": "printables_api",
                                    "models": models
                                });
                            }
                        }
                    }
                }
            }
            return json!({
                "status": "ok",
                "query": q,
                "source": "fallback_urls",
                "catalogs": [
                    format!("https://www.printables.com/search/models?q={}", q.replace(' ', "+")),
                    format!("https://www.thingiverse.com/search?q={}", q.replace(' ', "+"))
                ]
            });
        }
        "download_market_model" => {
            let url = args.get("url").and_then(|v| v.as_str()).unwrap_or("").trim();
            if !url.starts_with("https://") && !url.starts_with("http://") {
                return json!({ "status": "error", "error": "Invalid model URL" });
            }
            let client = match reqwest::Client::builder().timeout(Duration::from_secs(20)).build() {
                Ok(c) => c,
                Err(e) => return json!({ "status": "error", "error": e.to_string() }),
            };
            return match client.get(url).send().await {
                Ok(r) if r.status().is_success() => match r.bytes().await {
                    Ok(bytes) => match parse_stl_summary(&bytes) {
                        Ok(sum) => json!({ "status": "ok", "bytes": bytes.len(), "stl_summary": sum }),
                        Err(_) => json!({ "status": "ok", "bytes": bytes.len() }),
                    },
                    Err(e) => json!({ "status": "error", "error": e.to_string() }),
                },
                Ok(r) => json!({ "status": "error", "error": format!("HTTP {}", r.status()) }),
                Err(e) => json!({ "status": "error", "error": e.to_string() }),
            };
        }
        _ => {}
    }

    if name == "slice_stl" {
        let filename = args
            .get("file")
            .or_else(|| args.get("filename"))
            .and_then(|v| v.as_str())
            .unwrap_or("model.stl");
        let b64 = args
            .get("stl_base64")
            .or_else(|| args.get("model_base64"))
            .and_then(|v| v.as_str())
            .unwrap_or("");
        if b64.is_empty() {
            return json!({
                "tool": name,
                "status": "error",
                "error": "Provide stl_base64 (or model_base64) containing the STL bytes."
            });
        }
        let Ok(bytes) = base64::engine::general_purpose::STANDARD.decode(b64.trim()) else {
            return json!({ "tool": name, "status": "error", "error": "Invalid base64 STL payload" });
        };
        let mut opts = SliceJobOptions::default();
        if let Some(infill) = args.get("infill_percent").and_then(|v| v.as_u64()) {
            opts.infill_percent = infill as u32;
        }
        if let Some(lh) = args.get("layer_height").and_then(|v| v.as_f64()) {
            opts.layer_height = lh;
        }
        return match run_orca_slice(filename, &bytes, &opts).await {
            Ok((stl_summary, gcode_summary, gcode)) => json!({
                "tool": name,
                "status": "ok",
                "filename": filename,
                "stl_summary": stl_summary,
                "gcode_summary": gcode_summary,
                "gcode_bytes": gcode.len()
            }),
            Err((_, err)) => json!({ "tool": name, "status": "error", "details": err }),
        };
    }

    let kind = args
        .get("kind")
        .and_then(|v| v.as_str())
        .unwrap_or("flashforge");
    let mr_url = moonraker_base_url(args);

    if (kind == "moonraker" || kind == "klipper") || (mr_url.is_some() && args.get("host").is_none()) {
        if let Some(base) = mr_url {
            let client = reqwest::Client::builder()
                .timeout(Duration::from_secs(10))
                .build()
                .unwrap();
            return match name {
                "get_printer_status" => {
                    let url = format!("{base}{}", moonraker::query_status_path());
                    match client.get(&url).send().await {
                        Ok(r) => r
                            .json::<Value>()
                            .await
                            .unwrap_or_else(|e| json!({ "error": e.to_string() })),
                        Err(e) => json!({ "tool": name, "status": "error", "error": e.to_string() }),
                    }
                }
                "set_temperatures" => {
                    let mut scripts = Vec::new();
                    if let Some(n) = args.get("nozzle").and_then(|v| v.as_f64()) {
                        scripts.push(moonraker::set_nozzle_gcode(n));
                    }
                    if let Some(b) = args.get("bed").and_then(|v| v.as_f64()) {
                        scripts.push(moonraker::set_bed_gcode(b));
                    }
                    let url = format!("{base}{}", moonraker::gcode_script_path());
                    let body = json!({ "script": scripts.join("\n") });
                    match client.post(&url).json(&body).send().await {
                        Ok(r) => json!({ "tool": name, "status": r.status().as_u16() }),
                        Err(e) => json!({ "tool": name, "status": "error", "error": e.to_string() }),
                    }
                }
                "send_gcode" => {
                    let script = args.get("script").and_then(|v| v.as_str()).unwrap_or("");
                    let url = format!("{base}{}", moonraker::gcode_script_path());
                    match client.post(&url).json(&json!({ "script": script })).send().await {
                        Ok(r) => json!({ "tool": name, "status": r.status().as_u16() }),
                        Err(e) => json!({ "tool": name, "status": "error", "error": e.to_string() }),
                    }
                }
                "emergency_stop" => {
                    match client.post(format!("{base}/printer/emergency_stop")).send().await {
                        Ok(r) => json!({ "tool": name, "status": r.status().as_u16() }),
                        Err(e) => json!({ "tool": name, "status": "error", "error": e.to_string() }),
                    }
                }
                "control_print_job" => {
                    let action = args.get("action").and_then(|v| v.as_str()).unwrap_or("");
                    if action == "start" {
                        let file = args.get("file").and_then(|v| v.as_str()).unwrap_or("");
                        match client
                            .post(format!("{base}/printer/print/start"))
                            .json(&json!({ "filename": file }))
                            .send()
                            .await
                        {
                            Ok(r) => json!({ "tool": name, "status": r.status().as_u16() }),
                            Err(e) => json!({ "tool": name, "status": "error", "error": e.to_string() }),
                        }
                    } else if let Some(path) = moonraker::print_action_path(action) {
                        match client.post(format!("{base}{path}")).send().await {
                            Ok(r) => json!({ "tool": name, "status": r.status().as_u16() }),
                            Err(e) => json!({ "tool": name, "status": "error", "error": e.to_string() }),
                        }
                    } else {
                        json!({ "tool": name, "status": "unsupported_action", "action": action })
                    }
                }
                "control_motion" => {
                    let script = if args.get("home").and_then(|v| v.as_bool()) == Some(true) {
                        moonraker::home_gcode().to_string()
                    } else {
                        let dx = args.get("dx").and_then(|v| v.as_f64()).unwrap_or(0.0);
                        let dy = args.get("dy").and_then(|v| v.as_f64()).unwrap_or(0.0);
                        let dz = args.get("dz").and_then(|v| v.as_f64()).unwrap_or(0.0);
                        let f = args.get("feedrate").and_then(|v| v.as_u64()).unwrap_or(6000) as u32;
                        moonraker::jog_gcode(dx, dy, dz, f)
                    };
                    let url = format!("{base}{}", moonraker::gcode_script_path());
                    match client.post(&url).json(&json!({ "script": script })).send().await {
                        Ok(r) => json!({ "tool": name, "status": r.status().as_u16() }),
                        Err(e) => json!({ "tool": name, "status": "error", "error": e.to_string() }),
                    }
                }
                "manage_gcode_files" => {
                    let action = args.get("action").and_then(|v| v.as_str()).unwrap_or("list");
                    if action == "delete" {
                        let file = args.get("file").and_then(|v| v.as_str()).unwrap_or("");
                        match client
                            .delete(format!("{base}/server/files/gcodes/{file}"))
                            .send()
                            .await
                        {
                            Ok(r) => json!({ "tool": name, "action": "delete", "status": r.status().as_u16() }),
                            Err(e) => json!({ "tool": name, "status": "error", "error": e.to_string() }),
                        }
                    } else {
                        match client.get(format!("{base}/server/files/list")).send().await {
                            Ok(r) => r
                                .json::<Value>()
                                .await
                                .unwrap_or_else(|e| json!({ "error": e.to_string() })),
                            Err(e) => json!({ "tool": name, "status": "error", "error": e.to_string() }),
                        }
                    }
                }
                "upload_gcode" => {
                    let file = args.get("file").and_then(|v| v.as_str()).unwrap_or("print.gcode");
                    let b64 = args
                        .get("content_base64")
                        .or_else(|| args.get("gcode_base64"))
                        .and_then(|v| v.as_str())
                        .unwrap_or("");
                    let print_now = args.get("start_after_upload").and_then(|v| v.as_bool()).unwrap_or(false);
                    let bytes = base64::engine::general_purpose::STANDARD
                        .decode(b64.trim())
                        .unwrap_or_default();
                    match upload_moonraker_gcode(&base, file, &bytes, print_now).await {
                        Ok(v) => v,
                        Err(e) => json!({ "tool": name, "status": "error", "error": e }),
                    }
                }
                "manage_filament_slots" => {
                    if let Some(idx) = args.get("slot_index").and_then(|v| v.as_u64()) {
                        let script = format!("T{idx}");
                        let url = format!("{base}{}", moonraker::gcode_script_path());
                        match client.post(&url).json(&json!({ "script": script })).send().await {
                            Ok(r) => json!({ "tool": name, "slot": idx, "status": r.status().as_u16() }),
                            Err(e) => json!({ "tool": name, "status": "error", "error": e.to_string() }),
                        }
                    } else {
                        match client.get(format!("{base}/printer/objects/query?ifs")).send().await {
                            Ok(r) => r
                                .json::<Value>()
                                .await
                                .unwrap_or_else(|e| json!({ "error": e.to_string() })),
                            Err(e) => json!({ "tool": name, "status": "error", "error": e.to_string() }),
                        }
                    }
                }
                _ => json!({ "tool": name, "status": "accepted", "arguments": args }),
            };
        }
    }

    let host = args
        .get("host")
        .and_then(|v| v.as_str())
        .map(str::to_string)
        .or_else(|| std::env::var("PRINTER_HOST").ok())
        .unwrap_or_default();
    let port = args
        .get("port")
        .and_then(|v| v.as_u64())
        .map(|p| p as u16)
        .or_else(|| {
            std::env::var("PRINTER_TCP_PORT")
                .ok()
                .and_then(|p| p.parse().ok())
        })
        .unwrap_or(8899);

    if host.trim().is_empty() {
        return json!({
            "tool": name,
            "status": "no_printer_configured",
            "hint": "Set PRINTER_HOST or MOONRAKER_URL/PRINTER_URL env var, or pass host in arguments.",
            "core_version": roamforge_core_version()
        });
    }

    match name {
        "get_printer_status" => {
            let temp_raw = send_ff_tcp(&host, port, flashforge_tcp::get_temps()).await;
            let prog_raw = send_ff_tcp(&host, port, flashforge_tcp::get_progress()).await;
            match (temp_raw, prog_raw) {
                (Ok(tr), Ok(pr)) => {
                    let (nozzle, bed) = flashforge_tcp::parse_m105(&tr);
                    let progress = flashforge_tcp::parse_m27_progress(&pr);
                    json!({
                        "tool": name,
                        "status": "ok",
                        "nozzle": nozzle,
                        "bed": bed,
                        "progress_percent": progress,
                        "raw_temps": tr,
                        "raw_progress": pr
                    })
                }
                (Err(e), _) | (_, Err(e)) => json!({ "tool": name, "status": "error", "error": e }),
            }
        }
        "set_temperatures" => {
            let mut results = Vec::new();
            if let Some(n) = args.get("nozzle").and_then(|v| v.as_f64()) {
                let cmd = flashforge_tcp::set_nozzle_temp(n);
                results.push(json!({ "nozzle": send_ff_tcp(&host, port, &cmd).await.ok() }));
            }
            if let Some(b) = args.get("bed").and_then(|v| v.as_f64()) {
                let cmd = flashforge_tcp::set_bed_temp(b);
                results.push(json!({ "bed": send_ff_tcp(&host, port, &cmd).await.ok() }));
            }
            json!({ "tool": name, "status": "ok", "results": results })
        }
        "send_gcode" => {
            let script = args.get("script").and_then(|v| v.as_str()).unwrap_or("");
            match send_ff_tcp(&host, port, script).await {
                Ok(resp) => json!({ "tool": name, "status": "ok", "response": resp }),
                Err(e) => json!({ "tool": name, "status": "error", "error": e }),
            }
        }
        "emergency_stop" => match send_ff_tcp(&host, port, flashforge_tcp::emergency_stop()).await {
            Ok(resp) => json!({ "tool": name, "status": "ok", "response": resp }),
            Err(e) => json!({ "tool": name, "status": "error", "error": e }),
        },
        "control_print_job" => {
            let action = args.get("action").and_then(|v| v.as_str()).unwrap_or("");
            if action == "start" {
                let file = args.get("file").and_then(|v| v.as_str()).unwrap_or("");
                let sel = flashforge_tcp::start_file(file);
                let r1 = send_ff_tcp(&host, port, &sel).await;
                let r2 = send_ff_tcp(&host, port, flashforge_tcp::resume_print()).await;
                return match (r1, r2) {
                    (Ok(a), Ok(b)) => json!({ "tool": name, "status": "ok", "select": a, "start": b }),
                    (Err(e), _) | (_, Err(e)) => json!({ "tool": name, "status": "error", "error": e }),
                };
            }
            let cmd = match action {
                "pause" => Some(flashforge_tcp::pause_print()),
                "resume" => Some(flashforge_tcp::resume_print()),
                "cancel" => Some(flashforge_tcp::cancel_print()),
                _ => None,
            };
            if let Some(c) = cmd {
                match send_ff_tcp(&host, port, c).await {
                    Ok(resp) => json!({ "tool": name, "status": "ok", "response": resp }),
                    Err(e) => json!({ "tool": name, "status": "error", "error": e }),
                }
            } else {
                json!({ "tool": name, "status": "unsupported_action", "action": action })
            }
        }
        "control_motion" => {
            let cmd = if args.get("home").and_then(|v| v.as_bool()) == Some(true) {
                flashforge_tcp::home_all().to_string()
            } else {
                let dx = args.get("dx").and_then(|v| v.as_f64()).unwrap_or(0.0);
                let dy = args.get("dy").and_then(|v| v.as_f64()).unwrap_or(0.0);
                let dz = args.get("dz").and_then(|v| v.as_f64()).unwrap_or(0.0);
                let f = args.get("feedrate").and_then(|v| v.as_u64()).unwrap_or(6000) as u32;
                flashforge_tcp::jog(dx, dy, dz, f)
            };
            match send_ff_tcp(&host, port, &cmd).await {
                Ok(resp) => json!({ "tool": name, "status": "ok", "response": resp }),
                Err(e) => json!({ "tool": name, "status": "error", "error": e }),
            }
        }
        "upload_gcode" => {
            let http_port = args.get("http_port").and_then(|v| v.as_u64()).unwrap_or(8898) as u16;
            let file = args.get("file").and_then(|v| v.as_str()).unwrap_or("print.gcode");
            let serial = args.get("serial_number").and_then(|v| v.as_str()).unwrap_or("");
            let check = args.get("check_code").and_then(|v| v.as_str()).unwrap_or("");
            let print_now = if args.get("start_after_upload").and_then(|v| v.as_bool()).unwrap_or(false) {
                "true"
            } else {
                "false"
            };
            let b64 = args
                .get("content_base64")
                .or_else(|| args.get("gcode_base64"))
                .and_then(|v| v.as_str())
                .unwrap_or("");
            let bytes = base64::engine::general_purpose::STANDARD
                .decode(b64.trim())
                .unwrap_or_default();
            match upload_flashforge_gcode_raw(&host, http_port, serial, check, print_now, file, &bytes).await {
                Ok((st, _)) => json!({ "tool": name, "status": st.as_u16() }),
                Err((_, e)) => json!({ "tool": name, "status": "error", "error": e }),
            }
        }
        _ => json!({
            "tool": name,
            "status": "unsupported_for_flashforge_tcp",
            "hint": "Use MOONRAKER_URL/PRINTER_URL for file management or filament slot queries."
        }),
    }
}

async fn capture_camera_snapshot(args: &Value) -> Value {
    let direct_url = args
        .get("snapshot_url")
        .and_then(|v| v.as_str())
        .map(str::to_string)
        .or_else(|| std::env::var("CAMERA_SNAPSHOT_URL").ok())
        .unwrap_or_default();

    let client = match reqwest::Client::builder()
        .timeout(Duration::from_secs(6))
        .build()
    {
        Ok(c) => c,
        Err(e) => return json!({ "error": e.to_string() }),
    };

    let mut snap_url = direct_url.trim().to_string();
    if snap_url.is_empty() {
        if let Some(base) = moonraker_base_url(args) {
            let list_url = format!("{base}/server/webcams/list");
            if let Ok(r) = client.get(&list_url).send().await {
                if let Ok(v) = r.json::<Value>().await {
                    if let Some(arr) = v
                        .get("result")
                        .and_then(|r| r.get("webcams"))
                        .and_then(|w| w.as_array())
                    {
                        for cam in arr {
                            let enabled = cam
                                .get("enabled")
                                .and_then(|e| e.as_bool())
                                .unwrap_or(true);
                            if enabled {
                                if let Some(u) = cam.get("snapshot_url").and_then(|s| s.as_str()) {
                                    if !u.trim().is_empty() {
                                        snap_url = if u.starts_with("http") {
                                            u.to_string()
                                        } else {
                                            format!("{base}/{}", u.trim_start_matches('/'))
                                        };
                                        break;
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    if snap_url.is_empty() {
        return json!({
            "error": "No camera snapshot URL configured. Set CAMERA_SNAPSHOT_URL or MOONRAKER_URL/PRINTER_URL."
        });
    }

    match client.get(&snap_url).send().await {
        Ok(resp) if resp.status().is_success() => {
            let mime = resp
                .headers()
                .get(header::CONTENT_TYPE)
                .and_then(|v| v.to_str().ok())
                .unwrap_or("image/jpeg")
                .split(';')
                .next()
                .unwrap_or("image/jpeg")
                .trim()
                .to_string();
            match resp.bytes().await {
                Ok(bytes) => {
                    let b64 = base64::engine::general_purpose::STANDARD.encode(&bytes);
                    json!({
                        "type": "image",
                        "data": b64,
                        "mimeType": mime
                    })
                }
                Err(e) => json!({ "error": e.to_string() }),
            }
        }
        Ok(resp) => json!({ "error": format!("Camera HTTP {}", resp.status()) }),
        Err(e) => json!({ "error": e.to_string() }),
    }
}

async fn mcp_rpc_value(req: Value) -> Value {
    let id = req.get("id").cloned().unwrap_or(Value::Null);
    let method = req.get("method").and_then(|v| v.as_str()).unwrap_or("");
    let tools = enabled_mcp_tools();
    match method {
        "initialize" => json!({
            "jsonrpc": "2.0",
            "id": id,
            "result": {
                "protocolVersion": "2024-11-05",
                "serverInfo": {
                    "name": "roamforge_server",
                    "version": env!("CARGO_PKG_VERSION"),
                },
                "capabilities": { "tools": {} }
            }
        }),
        "tools/list" => json!({
            "jsonrpc": "2.0",
            "id": id,
            "result": { "tools": tools }
        }),
        "tools/call" => {
            let params = req.get("params").cloned().unwrap_or_else(|| json!({}));
            let name = params.get("name").and_then(|v| v.as_str()).unwrap_or("");
            if !tools.iter().any(|t| t.name == name) {
                return json!({
                    "jsonrpc": "2.0",
                    "id": id,
                    "error": { "code": -32602, "message": format!("Unknown or disabled MCP tool: {name}") }
                });
            }
            let args = params.get("arguments").cloned().unwrap_or_else(|| json!({}));
            if name == "get_camera_snapshot" {
                let item = capture_camera_snapshot(&args).await;
                if item.get("type").and_then(|v| v.as_str()) == Some("image") {
                    return json!({
                        "jsonrpc": "2.0",
                        "id": id,
                        "result": { "content": [item] }
                    });
                }
                return json!({
                    "jsonrpc": "2.0",
                    "id": id,
                    "result": {
                        "isError": true,
                        "content": [{ "type": "text", "text": item.to_string() }]
                    }
                });
            }
            let result = execute_mcp_tool(name, &args).await;
            json!({
                "jsonrpc": "2.0",
                "id": id,
                "result": {
                    "content": [{
                        "type": "text",
                        "text": result.to_string()
                    }]
                }
            })
        }
        _ => json!({
            "jsonrpc": "2.0",
            "id": id,
            "error": { "code": -32601, "message": format!("Method not handled: {method}") }
        }),
    }
}

async fn mcp_rpc(headers: HeaderMap, Json(req): Json<Value>) -> Response {
    if !mcp_enabled() {
        return (
            StatusCode::NOT_FOUND,
            Json(json!({ "error": "MCP is disabled (ENABLE_MCP=0)" })),
        )
            .into_response();
    }
    if let Err(r) = check_auth(&headers) {
        return r;
    }
    Json(mcp_rpc_value(req).await).into_response()
}

pub fn build_router() -> Router {
    let base = Router::new()
        .route("/health", get(health))
        .route("/mcp/tools", get(list_mcp_tools))
        .route("/mcp", post(mcp_rpc))
        .route("/state", get(get_state).put(put_state))
        .route("/slice", post(slice_endpoint))
        .route("/inspect/stl", post(inspect_stl))
        .route("/inspect/gcode", post(inspect_gcode))
        .route("/profiles/orca", post(build_orca_profiles))
        .route("/proxy/flashforge/http", post(proxy_flashforge_http))
        .route("/proxy/flashforge/tcp", post(proxy_flashforge_tcp))
        .route("/proxy/flashforge/upload", post(proxy_flashforge_upload));

    let static_dir = std::env::var("STATIC_DIR").unwrap_or_else(|_| "static".to_string());
    if Path::new(&static_dir).is_dir() {
        base.fallback_service(ServeDir::new(static_dir))
    } else {
        base
    }
}

async fn run_stdio_mcp() {
    let stdin = BufReader::new(tokio::io::stdin());
    let mut lines = stdin.lines();
    let mut stdout = tokio::io::stdout();
    while let Ok(Some(line)) = lines.next_line().await {
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        let resp = match serde_json::from_str::<Value>(trimmed) {
            Ok(req) => mcp_rpc_value(req).await,
            Err(e) => json!({
                "jsonrpc": "2.0",
                "id": Value::Null,
                "error": { "code": -32700, "message": format!("Parse error: {e}") }
            }),
        };
        let encoded = format!("{resp}\n");
        if stdout.write_all(encoded.as_bytes()).await.is_err() {
            break;
        }
        let _ = stdout.flush().await;
    }
}

#[tokio::main]
async fn main() {
    if std::env::args().any(|a| a == "--stdio") {
        run_stdio_mcp().await;
        return;
    }
    let port: u16 = std::env::var("PORT")
        .ok()
        .and_then(|v| v.parse().ok())
        .unwrap_or(8787);
    let addr = SocketAddr::from(([0, 0, 0, 0], port));
    println!("roamforge_server listening on http://{addr}");
    let listener = tokio::net::TcpListener::bind(addr)
        .await
        .expect("failed to bind TCP listener");
    axum::serve(listener, build_router())
        .await
        .expect("server exited with error");
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_printer_hosts() {
        assert!(validate_printer_host("192.168.1.50", 8898).is_ok());
        assert!(validate_printer_host("http://192.168.1.50", 8898).is_err());
        assert!(validate_printer_host("", 8898).is_err());
        assert!(validate_printer_host("192.168.1.50", 0).is_err());
    }

    #[tokio::test]
    async fn mcp_rpc_handles_init_list_and_errors() {
        let init = mcp_rpc_value(json!({ "jsonrpc": "2.0", "id": 1, "method": "initialize" })).await;
        assert_eq!(init["result"]["serverInfo"]["name"], "roamforge_server");

        let list = mcp_rpc_value(json!({ "jsonrpc": "2.0", "id": 2, "method": "tools/list" })).await;
        assert_eq!(list["result"]["tools"].as_array().unwrap().len(), 18);

        let bad = mcp_rpc_value(json!({
            "jsonrpc": "2.0",
            "id": 3,
            "method": "tools/call",
            "params": { "name": "does_not_exist" }
        }))
        .await;
        assert_eq!(bad["error"]["code"], -32602);
    }
}
