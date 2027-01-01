use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use thiserror::Error;

#[derive(Debug, Error)]
pub enum SlicerError {
    #[error("Slicer backend unavailable: {0}")]
    Unavailable(String),
    #[error("Invalid STL input: {0}")]
    InvalidInput(String),
    #[error("Slicing failed: {0}")]
    Failed(String),
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SliceJobOptions {
    pub layer_height: f64,
    pub initial_layer_height: f64,
    pub seam_position: String,
    pub wall_loops: u32,
    pub top_shell_layers: u32,
    pub bottom_shell_layers: u32,
    pub infill_percent: u32,
    pub infill_pattern: String,
    pub outer_wall_speed: u32,
    pub inner_wall_speed: u32,
    pub infill_speed: u32,
    pub travel_speed: u32,
    pub enable_supports: bool,
    pub support_type: String,
    pub support_threshold_angle: u32,
    pub support_on_build_plate_only: bool,
    pub brim_type: String,
    pub brim_width: f64,
    pub skirt_loops: u32,
    pub nozzle_temp: u32,
    pub bed_temp: u32,
    pub fan_max_speed: u32,
    pub gcode_flavor: String,
    pub plate_width: f64,
    pub plate_depth: f64,
    pub plate_height: f64,
    pub nozzle_diameter: f64,
    pub start_gcode: String,
    pub end_gcode: String,
    pub scale: f64,
    pub rotation_z_deg: f64,
}

impl Default for SliceJobOptions {
    fn default() -> Self {
        Self {
            layer_height: 0.20,
            initial_layer_height: 0.20,
            seam_position: "aligned".into(),
            wall_loops: 3,
            top_shell_layers: 4,
            bottom_shell_layers: 3,
            infill_percent: 15,
            infill_pattern: "gyroid".into(),
            outer_wall_speed: 120,
            inner_wall_speed: 200,
            infill_speed: 250,
            travel_speed: 400,
            enable_supports: false,
            support_type: "tree(auto)".into(),
            support_threshold_angle: 30,
            support_on_build_plate_only: false,
            brim_type: "no_brim".into(),
            brim_width: 5.0,
            skirt_loops: 1,
            nozzle_temp: 210,
            bed_temp: 60,
            fan_max_speed: 100,
            gcode_flavor: "klipper".into(),
            plate_width: 220.0,
            plate_depth: 220.0,
            plate_height: 220.0,
            nozzle_diameter: 0.4,
            start_gcode: String::new(),
            end_gcode: String::new(),
            scale: 1.0,
            rotation_z_deg: 0.0,
        }
    }
}

impl SliceJobOptions {
    pub fn to_machine_profile_json(&self) -> Value {
        let w = self.plate_width.round() as i64;
        let d = self.plate_depth.round() as i64;
        let h = self.plate_height.round() as i64;
        let mut obj = json!({
            "type": "machine",
            "from": "system",
            "name": "RoamForge Machine",
            "printer_settings_id": "RoamForge Machine",
            "gcode_flavor": self.gcode_flavor,
            "use_relative_e_distances": "1",
            "layer_change_gcode": ";LAYER_CHANGE\nG92 E0",
            "printable_area": ["0x0", format!("{w}x0"), format!("{w}x{d}"), format!("0x{d}")],
            "printable_height": h.to_string(),
            "nozzle_diameter": [self.nozzle_diameter.to_string()],
        });
        if !self.start_gcode.trim().is_empty() {
            obj["machine_start_gcode"] = json!(self.start_gcode);
        }
        if !self.end_gcode.trim().is_empty() {
            obj["machine_end_gcode"] = json!(self.end_gcode);
        }
        obj
    }

    pub fn to_process_profile_json(&self) -> Value {
        json!({
            "type": "process",
            "from": "system",
            "name": "RoamForge Process",
            "print_settings_id": "RoamForge Process",
            "compatible_printers": ["RoamForge Machine"],
            "layer_height": format!("{:.2}", self.layer_height),
            "initial_layer_print_height": format!("{:.2}", self.initial_layer_height),
            "seam_position": self.seam_position,
            "wall_loops": self.wall_loops.to_string(),
            "top_shell_layers": self.top_shell_layers.to_string(),
            "bottom_shell_layers": self.bottom_shell_layers.to_string(),
            "sparse_infill_density": format!("{}%", self.infill_percent),
            "sparse_infill_pattern": self.infill_pattern,
            "outer_wall_speed": self.outer_wall_speed.to_string(),
            "inner_wall_speed": self.inner_wall_speed.to_string(),
            "sparse_infill_speed": self.infill_speed.to_string(),
            "travel_speed": self.travel_speed.to_string(),
            "enable_support": if self.enable_supports { "1" } else { "0" },
            "support_type": self.support_type,
            "support_threshold_angle": self.support_threshold_angle.to_string(),
            "support_on_build_plate_only": if self.support_on_build_plate_only { "1" } else { "0" },
            "brim_type": self.brim_type,
            "brim_width": format!("{:.1}", self.brim_width),
            "skirt_loops": self.skirt_loops.to_string(),
        })
    }

    pub fn to_filament_profile_json(&self) -> Value {
        json!({
            "type": "filament",
            "from": "system",
            "name": "RoamForge Filament",
            "filament_settings_id": ["RoamForge Filament"],
            "compatible_printers": ["RoamForge Machine"],
            "nozzle_temperature": [self.nozzle_temp.to_string()],
            "nozzle_temperature_initial_layer": [self.nozzle_temp.to_string()],
            "hot_plate_temp": [self.bed_temp.to_string()],
            "hot_plate_temp_initial_layer": [self.bed_temp.to_string()],
            "textured_plate_temp": [self.bed_temp.to_string()],
            "textured_plate_temp_initial_layer": [self.bed_temp.to_string()],
            "fan_max_speed": [self.fan_max_speed.to_string()],
        })
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SliceResult {
    pub gcode: String,
    pub backend_id: String,
    pub layer_count: u32,
    pub estimated_time_seconds: Option<u64>,
    pub filament_grams: Option<f64>,
}

/// Pluggable backend trait implemented by native libslic3r FFI, browser engine-st.wasm,
/// or a remote RoamForge slice server.
pub trait SlicerEngine {
    fn backend_id(&self) -> &'static str;
    fn is_available(&self) -> bool;
    fn slice_stl(&self, stl_bytes: &[u8], options: &SliceJobOptions) -> Result<SliceResult, SlicerError>;
}
