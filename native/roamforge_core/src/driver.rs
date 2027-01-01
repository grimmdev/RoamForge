use crate::models::TempReading;

/// Stock FlashForge LAN TCP command builders (port 8899, CRLF terminated).
pub mod flashforge_tcp {
    use super::TempReading;

    pub fn request_control() -> &'static str {
        "~M601 S1\r\n"
    }

    pub fn release_control() -> &'static str {
        "~M602\r\n"
    }

    pub fn get_temps() -> &'static str {
        "~M105\r\n"
    }

    pub fn get_progress() -> &'static str {
        "~M27\r\n"
    }

    pub fn get_status() -> &'static str {
        "~M119\r\n"
    }

    pub fn set_nozzle_temp(target_c: f64) -> String {
        format!("~M104 S{} T0\r\n", target_c.round().max(0.0) as u32)
    }

    pub fn set_bed_temp(target_c: f64) -> String {
        format!("~M140 S{}\r\n", target_c.round().max(0.0) as u32)
    }

    pub fn set_fan_speed(speed_0_to_1: f64) -> String {
        let clamped = speed_0_to_1.clamp(0.0, 1.0);
        if clamped <= 0.0 {
            "~M107\r\n".to_string()
        } else {
            format!("~M106 S{}\r\n", (clamped * 255.0).round() as u32)
        }
    }

    pub fn home_all() -> &'static str {
        "~G28\r\n"
    }

    pub fn pause_print() -> &'static str {
        "~M25\r\n"
    }

    pub fn resume_print() -> &'static str {
        "~M24\r\n"
    }

    pub fn cancel_print() -> &'static str {
        "~M26\r\n"
    }

    pub fn emergency_stop() -> &'static str {
        "~M112\r\n"
    }

    pub fn start_file(filename: &str) -> String {
        format!("~M23 0:/user/{filename}\r\n")
    }

    pub fn jog(dx: f64, dy: f64, dz: f64, feedrate: u32) -> String {
        format!("~G91\r\n~G1 X{dx:.2} Y{dy:.2} Z{dz:.2} F{feedrate}\r\n~G90\r\n")
    }

    /// Parses nozzle (`T0:cur /tar`) and bed (`B:cur /tar`) temperatures from an `M105` reply.
    pub fn parse_m105(reply: &str) -> (Option<TempReading>, Option<TempReading>) {
        (parse_pair(reply, "T0:"), parse_pair(reply, "B:"))
    }

    fn parse_pair(reply: &str, prefix: &str) -> Option<TempReading> {
        let idx = reply.find(prefix)?;
        let rest = &reply[idx + prefix.len()..];
        let mut chars = rest.chars().peekable();
        let mut cur = String::new();
        while let Some(&c) = chars.peek() {
            if c.is_ascii_digit() || c == '.' || c == '-' {
                cur.push(c);
                chars.next();
            } else {
                break;
            }
        }
        while let Some(&c) = chars.peek() {
            if c == ' ' || c == '/' {
                chars.next();
            } else {
                break;
            }
        }
        let mut tar = String::new();
        while let Some(&c) = chars.peek() {
            if c.is_ascii_digit() || c == '.' || c == '-' {
                tar.push(c);
                chars.next();
            } else {
                break;
            }
        }
        Some(TempReading {
            current: cur.parse().ok()?,
            target: tar.parse().ok().unwrap_or(0.0),
        })
    }

    /// Parses `SD printing byte cur/total` from an `M27` reply into a percentage (0..100).
    pub fn parse_m27_progress(reply: &str) -> Option<f64> {
        let idx = reply.find("byte ")?;
        let rest = reply[idx + 5..].split_whitespace().next()?;
        let (cur_s, total_s) = rest.split_once('/')?;
        let cur: f64 = cur_s.parse().ok()?;
        let total: f64 = total_s.parse().ok()?;
        if total <= 0.0 {
            return Some(0.0);
        }
        Some((cur / total * 100.0).clamp(0.0, 100.0))
    }
}

/// Moonraker / Klipper HTTP endpoint & G-code helpers.
pub mod moonraker {
    pub fn query_status_path() -> &'static str {
        "/printer/objects/query?extruder&heater_bed&print_stats&virtual_sdcard"
    }

    pub fn gcode_script_path() -> &'static str {
        "/printer/gcode/script"
    }

    pub fn set_nozzle_gcode(target_c: f64) -> String {
        format!("SET_HEATER_TEMPERATURE HEATER=extruder TARGET={:.1}", target_c.max(0.0))
    }

    pub fn set_bed_gcode(target_c: f64) -> String {
        format!("SET_HEATER_TEMPERATURE HEATER=heater_bed TARGET={:.1}", target_c.max(0.0))
    }

    pub fn home_gcode() -> &'static str {
        "G28"
    }

    pub fn jog_gcode(dx: f64, dy: f64, dz: f64, feedrate: u32) -> String {
        format!(
            "G91\nG1 X{dx:.2} Y{dy:.2} Z{dz:.2} F{feedrate}\nG90"
        )
    }

    pub fn print_action_path(action: &str) -> Option<&'static str> {
        match action {
            "pause" => Some("/printer/print/pause"),
            "resume" => Some("/printer/print/resume"),
            "cancel" => Some("/printer/print/cancel"),
            _ => None,
        }
    }
}
