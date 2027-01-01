use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct TempPreset {
    pub id: String,
    pub name: String,
    pub nozzle_c: f64,
    pub bed_c: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct GcodeScript {
    pub id: String,
    pub name: String,
    pub script: String,
    #[serde(default)]
    pub description: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct SpoolRecord {
    pub id: String,
    pub brand: String,
    pub material: String,
    pub color_hex: String,
    pub total_grams: f64,
    pub remaining_grams: f64,
    #[serde(default)]
    pub nozzle_temp_c: Option<f64>,
    #[serde(default)]
    pub bed_temp_c: Option<f64>,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct PrintHistoryEntry {
    pub id: String,
    pub filename: String,
    pub printer_name: String,
    pub status: String,
    pub duration_seconds: u64,
    pub filament_grams: f64,
    pub timestamp_ms: u64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct TempSample {
    pub timestamp_ms: u64,
    pub nozzle_current: f64,
    pub nozzle_target: f64,
    pub bed_current: f64,
    pub bed_target: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct AppDataStore {
    #[serde(default)]
    pub printers: Vec<serde_json::Value>,
    #[serde(default)]
    pub active_printer_id: Option<String>,
    #[serde(default)]
    pub temp_presets: Vec<TempPreset>,
    #[serde(default)]
    pub gcode_scripts: Vec<GcodeScript>,
    #[serde(default)]
    pub spools: Vec<SpoolRecord>,
    #[serde(default)]
    pub print_history: Vec<PrintHistoryEntry>,
    #[serde(default)]
    pub temp_history: Vec<TempSample>,
    #[serde(default)]
    pub extra: std::collections::BTreeMap<String, serde_json::Value>,
}

impl AppDataStore {
    pub fn upsert_temp_preset(&mut self, item: TempPreset) {
        if let Some(existing) = self.temp_presets.iter_mut().find(|p| p.id == item.id) {
            *existing = item;
        } else {
            self.temp_presets.push(item);
        }
    }

    pub fn delete_temp_preset(&mut self, id: &str) -> bool {
        let before = self.temp_presets.len();
        self.temp_presets.retain(|p| p.id != id);
        self.temp_presets.len() != before
    }

    pub fn upsert_gcode_script(&mut self, item: GcodeScript) {
        if let Some(existing) = self.gcode_scripts.iter_mut().find(|s| s.id == item.id) {
            *existing = item;
        } else {
            self.gcode_scripts.push(item);
        }
    }

    pub fn delete_gcode_script(&mut self, id: &str) -> bool {
        let before = self.gcode_scripts.len();
        self.gcode_scripts.retain(|s| s.id != id);
        self.gcode_scripts.len() != before
    }

    pub fn upsert_spool(&mut self, item: SpoolRecord) {
        if let Some(existing) = self.spools.iter_mut().find(|s| s.id == item.id) {
            *existing = item;
        } else {
            self.spools.push(item);
        }
    }

    pub fn delete_spool(&mut self, id: &str) -> bool {
        let before = self.spools.len();
        self.spools.retain(|s| s.id != id);
        self.spools.len() != before
    }

    pub fn push_temp_sample(&mut self, sample: TempSample, max_samples: usize) {
        self.temp_history.push(sample);
        if max_samples > 0 && self.temp_history.len() > max_samples {
            let excess = self.temp_history.len() - max_samples;
            self.temp_history.drain(0..excess);
        }
    }

    pub fn to_json(&self) -> Result<String, serde_json::Error> {
        serde_json::to_string(self)
    }

    pub fn from_json(raw: &str) -> Result<Self, serde_json::Error> {
        serde_json::from_str(raw)
    }
}
