use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum PrinterKind {
    FlashForgeLan,
    MoonrakerKlipper,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize, Default)]
#[serde(rename_all = "snake_case")]
pub enum PrinterStatus {
    #[default]
    Disconnected,
    Idle,
    Printing,
    Paused,
    Complete,
    Error,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct PrinterConfig {
    pub id: String,
    pub name: String,
    pub kind: PrinterKind,
    pub host: String,
    pub port: u16,
    #[serde(default)]
    pub serial_number: String,
    #[serde(default)]
    pub check_code: String,
    #[serde(default = "default_plate_dim")]
    pub plate_width: f64,
    #[serde(default = "default_plate_dim")]
    pub plate_depth: f64,
    #[serde(default = "default_plate_dim")]
    pub plate_height: f64,
    #[serde(default = "default_nozzle_diameter")]
    pub nozzle_diameter: f64,
}

fn default_plate_dim() -> f64 {
    220.0
}

fn default_nozzle_diameter() -> f64 {
    0.4
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct TempReading {
    pub current: f64,
    pub target: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct FilamentSlot {
    pub index: usize,
    pub material: String,
    pub color_hex: u32,
    pub remaining_grams: Option<f64>,
    pub active: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct PrinterTelemetry {
    pub status: PrinterStatus,
    pub nozzle: TempReading,
    pub bed: TempReading,
    pub progress_percent: f64,
    pub current_layer: u32,
    pub total_layers: u32,
    pub elapsed_seconds: u64,
    pub remaining_seconds: u64,
    pub active_file: Option<String>,
    pub part_fan_speed: f64,
    pub speed_factor_percent: u16,
    pub flow_factor_percent: u16,
    pub z_offset_mm: f64,
    pub led_on: bool,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct RemoteGcodeFile {
    pub name: String,
    pub size_bytes: u64,
    pub modified_epoch_s: Option<u64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ConsoleEntry {
    pub timestamp_ms: u64,
    pub direction: String,
    pub message: String,
}

#[derive(Debug, Clone, Copy, Serialize, Deserialize, Default)]
pub struct PrinterCapabilities {
    pub supports_macros: bool,
    pub supports_console: bool,
    pub supports_ifs: bool,
    pub supports_file_upload: bool,
}
