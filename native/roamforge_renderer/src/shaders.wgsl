struct CameraUniform {
    mvp: mat4x4<f32>,
    key_light: vec4<f32>,
    fill_light: vec4<f32>,
    base_color: vec4<f32>,
};

@group(0) @binding(0)
var<uniform> cam: CameraUniform;

struct MeshIn {
    @location(0) pos: vec3<f32>,
    @location(1) normal: vec3<f32>,
};

struct MeshOut {
    @builtin(position) clip_pos: vec4<f32>,
    @location(0) world_normal: vec3<f32>,
};

@vertex
fn vs_mesh(in: MeshIn) -> MeshOut {
    var out: MeshOut;
    out.clip_pos = cam.mvp * vec4<f32>(in.pos, 1.0);
    out.world_normal = normalize(in.normal);
    return out;
}

@fragment
fn fs_mesh(in: MeshOut) -> @location(0) vec4<f32> {
    let n = normalize(in.world_normal);
    let key = max(dot(n, normalize(cam.key_light.xyz)), 0.0);
    let fill = max(dot(n, normalize(cam.fill_light.xyz)), 0.0) * 0.35;
    let lum = clamp(0.28 + key * 0.62 + fill, 0.20, 1.0);
    return vec4<f32>(cam.base_color.rgb * lum, cam.base_color.a);
}

struct LineIn {
    @location(0) pos: vec3<f32>,
    @location(1) color: vec4<f32>,
};

struct LineOut {
    @builtin(position) clip_pos: vec4<f32>,
    @location(0) color: vec4<f32>,
};

@vertex
fn vs_line(in: LineIn) -> LineOut {
    var out: LineOut;
    out.clip_pos = cam.mvp * vec4<f32>(in.pos, 1.0);
    out.color = in.color;
    return out;
}

@fragment
fn fs_line(in: LineOut) -> @location(0) vec4<f32> {
    return in.color;
}

struct RibbonIn {
    @location(0) p0: vec3<f32>,
    @location(1) p1: vec3<f32>,
};

// Expands each (p0, p1) extrusion segment into a 3-face outward CCW 3D ribbon
// (top + right wall + left wall) directly in the vertex shader (24 bytes/segment).
@vertex
fn vs_ribbon(@builtin(vertex_index) vid: u32, in: RibbonIn) -> MeshOut {
    let half_w: f32 = 0.18;
    let half_h: f32 = 0.105;

    let dir = in.p1 - in.p0;
    let len = max(length(dir), 1e-4);
    let fwd = dir / len;
    let raw_side = vec3<f32>(-fwd.y, fwd.x, 0.0);
    let side_len = length(raw_side);
    let right_dir = select(vec3<f32>(1.0, 0.0, 0.0), raw_side / side_len, side_len > 1e-4);
    let right = right_dir * half_w;
    let up = vec3<f32>(0.0, 0.0, half_h);

    let tl0 = in.p0 - right + up;
    let tr0 = in.p0 + right + up;
    let tl1 = in.p1 - right + up;
    let tr1 = in.p1 + right + up;
    let bl0 = in.p0 - right - up;
    let br0 = in.p0 + right - up;
    let bl1 = in.p1 - right - up;
    let br1 = in.p1 + right - up;

    var pos = tl0;
    var n = vec3<f32>(0.0, 0.0, 1.0);

    switch (vid) {
        // Top face (+Z outward CCW)
        case 0u: { pos = tl0; n = vec3<f32>(0.0, 0.0, 1.0); }
        case 1u: { pos = tr1; n = vec3<f32>(0.0, 0.0, 1.0); }
        case 2u: { pos = tr0; n = vec3<f32>(0.0, 0.0, 1.0); }
        case 3u: { pos = tl0; n = vec3<f32>(0.0, 0.0, 1.0); }
        case 4u: { pos = tl1; n = vec3<f32>(0.0, 0.0, 1.0); }
        case 5u: { pos = tr1; n = vec3<f32>(0.0, 0.0, 1.0); }
        // Right side wall (+right_dir outward CCW)
        case 6u: { pos = tr0; n = right_dir; }
        case 7u: { pos = br1; n = right_dir; }
        case 8u: { pos = br0; n = right_dir; }
        case 9u: { pos = tr0; n = right_dir; }
        case 10u: { pos = tr1; n = right_dir; }
        case 11u: { pos = br1; n = right_dir; }
        // Left side wall (-right_dir outward CCW)
        case 12u: { pos = tl1; n = -right_dir; }
        case 13u: { pos = bl0; n = -right_dir; }
        case 14u: { pos = bl1; n = -right_dir; }
        case 15u: { pos = tl1; n = -right_dir; }
        case 16u: { pos = tl0; n = -right_dir; }
        default: { pos = bl0; n = -right_dir; }
    }

    var out: MeshOut;
    out.clip_pos = cam.mvp * vec4<f32>(pos, 1.0);
    out.world_normal = n;
    return out;
}
