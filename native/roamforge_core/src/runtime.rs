use crate::models::{PrinterConfig, PrinterTelemetry};
use crate::store::{AppDataStore, GcodeScript, PrintHistoryEntry, SpoolRecord, TempPreset, TempSample};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};
use std::collections::HashMap;

/// Stateful headless Rust application runtime designed so Flutter can render
/// immutable snapshots and dispatch user intents.
#[derive(Debug, Clone, Serialize, Deserialize, Default)]
pub struct RoamForgeRuntime {
    pub printers: Vec<PrinterConfig>,
    pub active_printer_id: Option<String>,
    pub telemetry: HashMap<String, PrinterTelemetry>,
    pub store: AppDataStore,
}

impl RoamForgeRuntime {
    pub fn new() -> Self {
        Self::default()
    }

    pub fn snapshot(&self) -> Value {
        let active_telemetry = self
            .active_printer_id
            .as_ref()
            .and_then(|id| self.telemetry.get(id))
            .cloned()
            .unwrap_or_default();
        json!({
            "printers": self.printers,
            "active_printer_id": self.active_printer_id,
            "active_telemetry": active_telemetry,
            "telemetry": self.telemetry,
            "store": self.store,
        })
    }

    /// Dispatches a JSON command envelope `{"action": "...", "payload": {...}}`.
    /// Returns the updated response JSON.
    pub fn dispatch(&mut self, cmd: &Value) -> Value {
        let action = cmd.get("action").and_then(|v| v.as_str()).unwrap_or("");
        let payload = cmd.get("payload").cloned().unwrap_or_else(|| json!({}));

        match action {
            "upsert_printer" => match serde_json::from_value::<PrinterConfig>(payload) {
                Ok(cfg) => {
                    let id = cfg.id.clone();
                    if let Some(existing) = self.printers.iter_mut().find(|p| p.id == id) {
                        *existing = cfg;
                    } else {
                        self.printers.push(cfg);
                    }
                    if self.active_printer_id.is_none() {
                        self.active_printer_id = Some(id.clone());
                    }
                    json!({ "ok": true, "id": id, "snapshot": self.snapshot() })
                }
                Err(e) => json!({ "ok": false, "error": e.to_string() }),
            },
            "remove_printer" => {
                let id = payload.get("id").and_then(|v| v.as_str()).unwrap_or("");
                let before = self.printers.len();
                self.printers.retain(|p| p.id != id);
                self.telemetry.remove(id);
                if self.active_printer_id.as_deref() == Some(id) {
                    self.active_printer_id = self.printers.first().map(|p| p.id.clone());
                }
                json!({ "ok": true, "removed": self.printers.len() != before, "snapshot": self.snapshot() })
            }
            "select_printer" => {
                let id = payload.get("id").and_then(|v| v.as_str()).map(str::to_string);
                if let Some(ref target) = id {
                    if !self.printers.iter().any(|p| &p.id == target) {
                        return json!({ "ok": false, "error": "Unknown printer id" });
                    }
                }
                self.active_printer_id = id;
                json!({ "ok": true, "snapshot": self.snapshot() })
            }
            "update_telemetry" => {
                let id = payload
                    .get("printer_id")
                    .and_then(|v| v.as_str())
                    .map(str::to_string)
                    .or_else(|| self.active_printer_id.clone());
                let Some(printer_id) = id else {
                    return json!({ "ok": false, "error": "No printer selected" });
                };
                let t_val = payload.get("telemetry").cloned().unwrap_or(payload);
                match serde_json::from_value::<PrinterTelemetry>(t_val) {
                    Ok(t) => {
                        self.telemetry.insert(printer_id, t);
                        json!({ "ok": true, "snapshot": self.snapshot() })
                    }
                    Err(e) => json!({ "ok": false, "error": e.to_string() }),
                }
            }
            "upsert_temp_preset" => match serde_json::from_value::<TempPreset>(payload) {
                Ok(p) => {
                    self.store.upsert_temp_preset(p);
                    json!({ "ok": true, "snapshot": self.snapshot() })
                }
                Err(e) => json!({ "ok": false, "error": e.to_string() }),
            },
            "delete_temp_preset" => {
                let id = payload.get("id").and_then(|v| v.as_str()).unwrap_or("");
                let removed = self.store.delete_temp_preset(id);
                json!({ "ok": true, "removed": removed, "snapshot": self.snapshot() })
            }
            "upsert_gcode_script" => match serde_json::from_value::<GcodeScript>(payload) {
                Ok(s) => {
                    self.store.upsert_gcode_script(s);
                    json!({ "ok": true, "snapshot": self.snapshot() })
                }
                Err(e) => json!({ "ok": false, "error": e.to_string() }),
            },
            "delete_gcode_script" => {
                let id = payload.get("id").and_then(|v| v.as_str()).unwrap_or("");
                let removed = self.store.delete_gcode_script(id);
                json!({ "ok": true, "removed": removed, "snapshot": self.snapshot() })
            }
            "upsert_spool" => match serde_json::from_value::<SpoolRecord>(payload) {
                Ok(s) => {
                    self.store.upsert_spool(s);
                    json!({ "ok": true, "snapshot": self.snapshot() })
                }
                Err(e) => json!({ "ok": false, "error": e.to_string() }),
            },
            "delete_spool" => {
                let id = payload.get("id").and_then(|v| v.as_str()).unwrap_or("");
                let removed = self.store.delete_spool(id);
                json!({ "ok": true, "removed": removed, "snapshot": self.snapshot() })
            }
            "record_temp_sample" => match serde_json::from_value::<TempSample>(payload) {
                Ok(s) => {
                    self.store.push_temp_sample(s, 360);
                    json!({ "ok": true, "snapshot": self.snapshot() })
                }
                Err(e) => json!({ "ok": false, "error": e.to_string() }),
            },
            "record_print_history" => match serde_json::from_value::<PrintHistoryEntry>(payload) {
                Ok(entry) => {
                    self.store.print_history.push(entry);
                    json!({ "ok": true, "snapshot": self.snapshot() })
                }
                Err(e) => json!({ "ok": false, "error": e.to_string() }),
            },
            "snapshot" => json!({ "ok": true, "snapshot": self.snapshot() }),
            _ => json!({ "ok": false, "error": format!("Unknown runtime action: {action}") }),
        }
    }
}
