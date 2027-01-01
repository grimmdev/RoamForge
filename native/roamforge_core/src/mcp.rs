use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct McpToolDef {
    pub name: &'static str,
    pub description: &'static str,
    pub input_schema: Value,
}

/// Canonical MCP tool registry shared by headless Rust server, stdio MCP, and docs.
pub fn mcp_tools() -> Vec<McpToolDef> {
    vec![
        McpToolDef {
            name: "get_printer_status",
            description: "Read current nozzle/bed temperatures, status, and print progress.",
            input_schema: json!({
                "type": "object",
                "properties": { "printer_id": { "type": "string" } }
            }),
        },
        McpToolDef {
            name: "set_temperatures",
            description: "Set nozzle and/or bed target temperatures in Celsius.",
            input_schema: json!({
                "type": "object",
                "properties": {
                    "nozzle": { "type": "number", "minimum": 0 },
                    "bed": { "type": "number", "minimum": 0 }
                }
            }),
        },
        McpToolDef {
            name: "slice_stl",
            description: "Slice an STL file using OrcaSlicer headless core and return G-code summary.",
            input_schema: json!({
                "type": "object",
                "required": ["file"],
                "properties": {
                    "file": { "type": "string" },
                    "profile": { "type": "string" },
                    "infill_percent": { "type": "integer", "minimum": 0, "maximum": 100 },
                    "layer_height": { "type": "number", "minimum": 0.04 }
                }
            }),
        },
        McpToolDef {
            name: "upload_gcode",
            description: "Upload a G-code file to the printer and optionally start printing.",
            input_schema: json!({
                "type": "object",
                "required": ["file"],
                "properties": {
                    "file": { "type": "string" },
                    "start_after_upload": { "type": "boolean" }
                }
            }),
        },
        McpToolDef {
            name: "control_print_job",
            description: "Start, pause, resume, or cancel the active print job.",
            input_schema: json!({
                "type": "object",
                "required": ["action"],
                "properties": {
                    "action": { "type": "string", "enum": ["start", "pause", "resume", "cancel"] },
                    "file": { "type": "string" }
                }
            }),
        },
        McpToolDef {
            name: "control_motion",
            description: "Home axes or jog toolhead by relative millimeters.",
            input_schema: json!({
                "type": "object",
                "properties": {
                    "home": { "type": "boolean" },
                    "dx": { "type": "number" },
                    "dy": { "type": "number" },
                    "dz": { "type": "number" },
                    "feedrate": { "type": "integer" }
                }
            }),
        },
        McpToolDef {
            name: "get_camera_snapshot",
            description: "Fetch the latest camera frame from the configured printer.",
            input_schema: json!({
                "type": "object",
                "properties": { "printer_id": { "type": "string" } }
            }),
        },
        McpToolDef {
            name: "manage_filament_slots",
            description: "List or update active filament spools and AMS/IFS slots.",
            input_schema: json!({
                "type": "object",
                "properties": {
                    "slot_index": { "type": "integer" },
                    "material": { "type": "string" },
                    "color_hex": { "type": "string" }
                }
            }),
        },
        McpToolDef {
            name: "manage_gcode_files",
            description: "List or delete G-code files stored on the printer.",
            input_schema: json!({
                "type": "object",
                "required": ["action"],
                "properties": {
                    "action": { "type": "string", "enum": ["list", "delete"] },
                    "file": { "type": "string" }
                }
            }),
        },
        McpToolDef {
            name: "send_gcode",
            description: "Send raw G-code commands directly to the printer.",
            input_schema: json!({
                "type": "object",
                "required": ["script"],
                "properties": {
                    "script": { "type": "string" }
                }
            }),
        },
        McpToolDef {
            name: "emergency_stop",
            description: "Trigger an immediate emergency stop (M112) on the printer.",
            input_schema: json!({
                "type": "object",
                "properties": {}
            }),
        },
        McpToolDef {
            name: "manage_temp_presets",
            description: "List, upsert, or delete saved nozzle/bed temperature presets.",
            input_schema: json!({
                "type": "object",
                "properties": {
                    "action": { "type": "string", "enum": ["list", "upsert", "delete"] },
                    "id": { "type": "string" },
                    "name": { "type": "string" },
                    "nozzle_c": { "type": "number" },
                    "bed_c": { "type": "number" }
                }
            }),
        },
        McpToolDef {
            name: "manage_gcode_scripts",
            description: "List, upsert, or delete saved custom G-code scripts/macros.",
            input_schema: json!({
                "type": "object",
                "properties": {
                    "action": { "type": "string", "enum": ["list", "upsert", "delete"] },
                    "id": { "type": "string" },
                    "name": { "type": "string" },
                    "script": { "type": "string" },
                    "description": { "type": "string" }
                }
            }),
        },
        McpToolDef {
            name: "manage_spools",
            description: "List, upsert, or delete filament spools in encrypted local inventory.",
            input_schema: json!({
                "type": "object",
                "properties": {
                    "action": { "type": "string", "enum": ["list", "upsert", "delete"] },
                    "id": { "type": "string" },
                    "brand": { "type": "string" },
                    "material": { "type": "string" },
                    "color_hex": { "type": "string" },
                    "total_grams": { "type": "number" },
                    "remaining_grams": { "type": "number" }
                }
            }),
        },
        McpToolDef {
            name: "get_print_history",
            description: "Read recent print job history entries from encrypted local storage.",
            input_schema: json!({
                "type": "object",
                "properties": { "limit": { "type": "integer", "minimum": 1 } }
            }),
        },
        McpToolDef {
            name: "get_temp_history",
            description: "Read recent nozzle and bed temperature telemetry samples.",
            input_schema: json!({
                "type": "object",
                "properties": { "limit": { "type": "integer", "minimum": 1 } }
            }),
        },
        McpToolDef {
            name: "search_market_models",
            description: "Search public 3D model catalogs for printable STL/3MF files.",
            input_schema: json!({
                "type": "object",
                "required": ["query"],
                "properties": {
                    "query": { "type": "string" },
                    "limit": { "type": "integer", "minimum": 1, "maximum": 50 }
                }
            }),
        },
        McpToolDef {
            name: "download_market_model",
            description: "Download a public 3D model file by HTTPS URL and inspect its STL summary.",
            input_schema: json!({
                "type": "object",
                "required": ["url"],
                "properties": {
                    "url": { "type": "string" }
                }
            }),
        },
    ]
}
