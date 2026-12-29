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
