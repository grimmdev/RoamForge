use serde::{Deserialize, Serialize};
use thiserror::Error;

#[derive(Debug, Error)]
pub enum StlError {
    #[error("STL data is empty")]
    Empty,
    #[error("Binary STL is truncated: expected {expected} bytes, got {actual}")]
    Truncated { expected: usize, actual: usize },
    #[error("ASCII STL contains no valid triangles")]
    NoTriangles,
    #[error("Failed to parse vertex coordinate in ASCII STL: {0}")]
    InvalidFloat(String),
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct StlSummary {
    pub is_binary: bool,
    pub triangle_count: usize,
    pub min: [f64; 3],
    pub max: [f64; 3],
    pub size: [f64; 3],
    pub center: [f64; 3],
    pub volume_cm3: f64,
    pub surface_area_cm2: f64,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct StlTriangle {
    pub a: [f32; 3],
    pub b: [f32; 3],
    pub c: [f32; 3],
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct StlMeshData {
    pub summary: StlSummary,
    pub triangles: Vec<StlTriangle>,
}

/// Parses binary or ASCII STL bytes into full triangle list + summary.
pub fn parse_stl_full(bytes: &[u8]) -> Result<StlMeshData, StlError> {
    let summary = parse_stl_summary(bytes)?;
    let mut triangles = Vec::with_capacity(summary.triangle_count);

    if summary.is_binary {
        for i in 0..summary.triangle_count {
            let base = 84 + i * 50;
            let read_v = |off: usize| {
                [
                    read_f32_le(bytes, off) as f32,
                    read_f32_le(bytes, off + 4) as f32,
                    read_f32_le(bytes, off + 8) as f32,
                ]
            };
            triangles.push(StlTriangle {
                a: read_v(base + 12),
                b: read_v(base + 24),
                c: read_v(base + 36),
            });
        }
    } else {
        let text = String::from_utf8_lossy(bytes);
        let mut verts: Vec<[f32; 3]> = Vec::with_capacity(3);
        for line in text.lines() {
            if let Some(rest) = line.trim().strip_prefix("vertex ") {
                let mut parts = rest.split_whitespace();
                let mut v = [0.0f32; 3];
                for item in &mut v {
                    let raw = parts
                        .next()
                        .ok_or_else(|| StlError::InvalidFloat(rest.to_string()))?;
                    *item = raw
                        .parse::<f32>()
                        .map_err(|_| StlError::InvalidFloat(raw.to_string()))?;
                }
                verts.push(v);
                if verts.len() == 3 {
                    triangles.push(StlTriangle {
                        a: verts[0],
                        b: verts[1],
                        c: verts[2],
                    });
                    verts.clear();
                }
            }
        }
    }

    Ok(StlMeshData { summary, triangles })
}

#[derive(Default)]
struct BoundsAcc {
    count: usize,
    min: [f64; 3],
    max: [f64; 3],
    signed_volume_mm3: f64,
    surface_area_mm2: f64,
    initialized: bool,
}

impl BoundsAcc {
    fn push_triangle(&mut self, a: [f64; 3], b: [f64; 3], c: [f64; 3]) {
        for v in [a, b, c] {
            if !self.initialized {
                self.min = v;
                self.max = v;
                self.initialized = true;
            } else {
                for i in 0..3 {
                    if v[i] < self.min[i] {
                        self.min[i] = v[i];
                    }
                    if v[i] > self.max[i] {
                        self.max[i] = v[i];
                    }
                }
            }
        }
        // Signed volume of tetrahedron with origin: a . (b x c) / 6
        let cross = [
            b[1] * c[2] - b[2] * c[1],
            b[2] * c[0] - b[0] * c[2],
            b[0] * c[1] - b[1] * c[0],
        ];
        self.signed_volume_mm3 += (a[0] * cross[0] + a[1] * cross[1] + a[2] * cross[2]) / 6.0;

        // Triangle surface area: 0.5 * |(b - a) x (c - a)|
        let ab = [b[0] - a[0], b[1] - a[1], b[2] - a[2]];
        let ac = [c[0] - a[0], c[1] - a[1], c[2] - a[2]];
        let n = [
            ab[1] * ac[2] - ab[2] * ac[1],
            ab[2] * ac[0] - ab[0] * ac[2],
            ab[0] * ac[1] - ab[1] * ac[0],
        ];
        self.surface_area_mm2 += 0.5 * (n[0] * n[0] + n[1] * n[1] + n[2] * n[2]).sqrt();
        self.count += 1;
    }

    fn finish(self, is_binary: bool) -> Result<StlSummary, StlError> {
        if self.count == 0 {
            return Err(StlError::NoTriangles);
        }
        let size = [
            self.max[0] - self.min[0],
            self.max[1] - self.min[1],
            self.max[2] - self.min[2],
        ];
        let center = [
            (self.min[0] + self.max[0]) * 0.5,
            (self.min[1] + self.max[1]) * 0.5,
            (self.min[2] + self.max[2]) * 0.5,
        ];
        Ok(StlSummary {
            is_binary,
            triangle_count: self.count,
            min: self.min,
            max: self.max,
            size,
            center,
            volume_cm3: self.signed_volume_mm3.abs() / 1000.0,
            surface_area_cm2: self.surface_area_mm2 / 100.0,
        })
    }
}

fn read_f32_le(bytes: &[u8], offset: usize) -> f64 {
    f32::from_le_bytes([
        bytes[offset],
        bytes[offset + 1],
        bytes[offset + 2],
        bytes[offset + 3],
    ]) as f64
}

fn is_binary_stl(bytes: &[u8]) -> bool {
    if bytes.len() < 84 {
        return false;
    }
    let tri_count = u32::from_le_bytes([bytes[80], bytes[81], bytes[82], bytes[83]]) as usize;
    let expected = 84usize.saturating_add(tri_count.saturating_mul(50));
    if expected == bytes.len() {
        return true;
    }
    // Some exporters append trailing padding; treat non-"solid" header as binary
    !bytes.starts_with(b"solid")
}

pub fn parse_stl_summary(bytes: &[u8]) -> Result<StlSummary, StlError> {
    if bytes.is_empty() {
        return Err(StlError::Empty);
    }

    if is_binary_stl(bytes) {
        let tri_count = u32::from_le_bytes([bytes[80], bytes[81], bytes[82], bytes[83]]) as usize;
        let expected = 84usize.saturating_add(tri_count.saturating_mul(50));
        if bytes.len() < expected {
            return Err(StlError::Truncated {
                expected,
                actual: bytes.len(),
            });
        }
        let mut acc = BoundsAcc::default();
        for i in 0..tri_count {
            let base = 84 + i * 50;
            // Skip normal (12 bytes), read 3 vertices (9 * f32)
            let a = [
                read_f32_le(bytes, base + 12),
                read_f32_le(bytes, base + 16),
                read_f32_le(bytes, base + 20),
            ];
            let b = [
                read_f32_le(bytes, base + 24),
                read_f32_le(bytes, base + 28),
                read_f32_le(bytes, base + 32),
            ];
            let c = [
                read_f32_le(bytes, base + 36),
                read_f32_le(bytes, base + 40),
                read_f32_le(bytes, base + 44),
            ];
            acc.push_triangle(a, b, c);
        }
        return acc.finish(true);
    }

    let text = String::from_utf8_lossy(bytes);
    let mut acc = BoundsAcc::default();
    let mut verts: Vec<[f64; 3]> = Vec::with_capacity(3);
    for line in text.lines() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("vertex ") {
            let mut parts = rest.split_whitespace();
            let mut v = [0.0f64; 3];
            for item in &mut v {
                let raw = parts
                    .next()
                    .ok_or_else(|| StlError::InvalidFloat(trimmed.to_string()))?;
                *item = raw
                    .parse::<f64>()
                    .map_err(|_| StlError::InvalidFloat(raw.to_string()))?;
            }
            verts.push(v);
            if verts.len() == 3 {
                acc.push_triangle(verts[0], verts[1], verts[2]);
                verts.clear();
            }
        }
    }
    acc.finish(false)
}
