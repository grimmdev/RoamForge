use bytemuck::{Pod, Zeroable};
use glam::{Mat4, Vec3};
use std::ffi::c_void;
use wgpu::util::DeviceExt;

#[repr(C)]
#[derive(Copy, Clone, Debug, Pod, Zeroable)]
pub struct MeshVertex {
    pub pos: [f32; 3],
    pub normal: [f32; 3],
}

#[repr(C)]
#[derive(Copy, Clone, Debug, Pod, Zeroable)]
pub struct LineVertex {
    pub pos: [f32; 3],
    pub color: [f32; 4],
}

#[repr(C)]
#[derive(Copy, Clone, Debug, Pod, Zeroable)]
struct CameraUniform {
    mvp: [[f32; 4]; 4],
    key_light: [f32; 4],
    fill_light: [f32; 4],
    base_color: [f32; 4],
}

#[repr(u32)]
#[derive(Copy, Clone, Debug, PartialEq, Eq)]
pub enum ViewMode {
    EditSolid = 0,
    EditWireframe = 1,
    PreviewGcode = 2,
}

#[repr(C)]
#[derive(Copy, Clone, Debug, Pod, Zeroable)]
struct RibbonInstance {
    p0: [f32; 3],
    p1: [f32; 3],
}

pub struct RoamForgeRenderer {
    device: wgpu::Device,
    queue: wgpu::Queue,
    mesh_pipeline: wgpu::RenderPipeline,
    ribbon_pipeline: wgpu::RenderPipeline,
    line_pipeline: wgpu::RenderPipeline,
    camera_buf: wgpu::Buffer,
    camera_bind_group: wgpu::BindGroup,
    muted_camera_buf: wgpu::Buffer,
    muted_camera_bind_group: wgpu::BindGroup,

    width: u32,
    height: u32,
    color_tex: wgpu::Texture,
    color_view: wgpu::TextureView,
    msaa_color_view: wgpu::TextureView,
    depth_view: wgpu::TextureView,
    readback_bufs: [wgpu::Buffer; 2],
    readback_slot: usize,
    pending_readback: Option<(usize, std::sync::mpsc::Receiver<Result<(), wgpu::BufferAsyncError>>)>,
    padded_bytes_per_row: u32,

    yaw: f32,
    pitch: f32,
    zoom: f32,
    plate_w: f32,
    plate_d: f32,
    mode: ViewMode,
    max_visible_layer: usize,
    base_color: [f32; 4],
    clear_color: [f64; 4],

    grid_buf: wgpu::Buffer,
    grid_vertex_count: u32,
    grid_dirty: bool,

    mesh_buf: Option<wgpu::Buffer>,
    mesh_vertex_count: u32,
    wire_buf: Option<wgpu::Buffer>,
    wire_vertex_count: u32,
    pending_wire_verts: Option<Vec<MeshVertex>>,
    mesh_scale: f32,
    mesh_rot_z_rad: f32,

    gcode_buf: Option<wgpu::Buffer>,
    gcode_layer_ends: Vec<u32>,
    gcode_travel_buf: Option<wgpu::Buffer>,
    gcode_travel_layer_ends: Vec<u32>,
}

impl RoamForgeRenderer {
    pub fn new(width: u32, height: u32) -> Result<Self, String> {
        // Align width to 64 px (256 bytes RGBA) so readback always uses a single bulk memcpy.
        let w = (width.max(1).div_ceil(64) * 64).min(2048);
        let h = height.max(1).min(1280);

        let instance = wgpu::Instance::default();
        let adapter = pollster::block_on(instance.request_adapter(&wgpu::RequestAdapterOptions {
            power_preference: wgpu::PowerPreference::HighPerformance,
            compatible_surface: None,
            force_fallback_adapter: false,
        }))
        .ok_or_else(|| "No compatible wgpu adapter found".to_string())?;

        let (device, queue) = pollster::block_on(adapter.request_device(
            &wgpu::DeviceDescriptor {
                label: Some("RoamForge Renderer Device"),
                required_features: wgpu::Features::empty(),
                required_limits: wgpu::Limits::default(),
                memory_hints: wgpu::MemoryHints::Performance,
            },
            None,
        ))
        .map_err(|e| format!("Failed to create wgpu device: {e}"))?;

        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("RoamForge Shaders"),
            source: wgpu::ShaderSource::Wgsl(include_str!("shaders.wgsl").into()),
        });

        let cam_uniform = CameraUniform {
            mvp: Mat4::IDENTITY.to_cols_array_2d(),
            key_light: [-0.35, -0.55, 0.76, 0.0],
            fill_light: [0.55, 0.45, 0.25, 0.0],
            base_color: [0.96, 0.62, 0.50, 1.0],
        };
        let camera_buf = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("Camera Uniform Buffer"),
            contents: bytemuck::bytes_of(&cam_uniform),
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        });

        let muted_camera_buf = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("Muted Camera Uniform Buffer"),
            contents: bytemuck::bytes_of(&cam_uniform),
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
        });

        let bind_group_layout = device.create_bind_group_layout(&wgpu::BindGroupLayoutDescriptor {
            label: Some("Camera Bind Group Layout"),
            entries: &[wgpu::BindGroupLayoutEntry {
                binding: 0,
                visibility: wgpu::ShaderStages::VERTEX_FRAGMENT,
                ty: wgpu::BindingType::Buffer {
                    ty: wgpu::BufferBindingType::Uniform,
                    has_dynamic_offset: false,
                    min_binding_size: None,
                },
                count: None,
            }],
        });

        let camera_bind_group = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("Camera Bind Group"),
            layout: &bind_group_layout,
            entries: &[wgpu::BindGroupEntry {
                binding: 0,
                resource: camera_buf.as_entire_binding(),
            }],
        });

        let muted_camera_bind_group = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: Some("Muted Camera Bind Group"),
            layout: &bind_group_layout,
            entries: &[wgpu::BindGroupEntry {
                binding: 0,
                resource: muted_camera_buf.as_entire_binding(),
            }],
        });

        let pipeline_layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: Some("RoamForge Pipeline Layout"),
            bind_group_layouts: &[&bind_group_layout],
            push_constant_ranges: &[],
        });

        let msaa_state = wgpu::MultisampleState {
            count: 4,
            mask: !0,
            alpha_to_coverage_enabled: false,
        };

        let mesh_pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("STL Solid Pipeline"),
            layout: Some(&pipeline_layout),
            vertex: wgpu::VertexState {
                module: &shader,
                entry_point: Some("vs_mesh"),
                buffers: &[wgpu::VertexBufferLayout {
                    array_stride: std::mem::size_of::<MeshVertex>() as wgpu::BufferAddress,
                    step_mode: wgpu::VertexStepMode::Vertex,
                    attributes: &wgpu::vertex_attr_array![0 => Float32x3, 1 => Float32x3],
                }],
                compilation_options: wgpu::PipelineCompilationOptions::default(),
            },
            fragment: Some(wgpu::FragmentState {
                module: &shader,
                entry_point: Some("fs_mesh"),
                targets: &[Some(wgpu::ColorTargetState {
                    format: wgpu::TextureFormat::Rgba8UnormSrgb,
                    blend: Some(wgpu::BlendState::REPLACE),
                    write_mask: wgpu::ColorWrites::ALL,
                })],
                compilation_options: wgpu::PipelineCompilationOptions::default(),
            }),
            primitive: wgpu::PrimitiveState {
                topology: wgpu::PrimitiveTopology::TriangleList,
                front_face: wgpu::FrontFace::Ccw,
                cull_mode: Some(wgpu::Face::Back),
                ..Default::default()
            },
            depth_stencil: Some(wgpu::DepthStencilState {
                format: wgpu::TextureFormat::Depth32Float,
                depth_write_enabled: true,
                depth_compare: wgpu::CompareFunction::Less,
                stencil: wgpu::StencilState::default(),
                bias: wgpu::DepthBiasState::default(),
            }),
            multisample: msaa_state,
            multiview: None,
            cache: None,
        });

        let ribbon_pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("G-Code Instanced Ribbon Pipeline"),
            layout: Some(&pipeline_layout),
            vertex: wgpu::VertexState {
                module: &shader,
                entry_point: Some("vs_ribbon"),
                buffers: &[wgpu::VertexBufferLayout {
                    array_stride: std::mem::size_of::<RibbonInstance>() as wgpu::BufferAddress,
                    step_mode: wgpu::VertexStepMode::Instance,
                    attributes: &wgpu::vertex_attr_array![0 => Float32x3, 1 => Float32x3],
                }],
                compilation_options: wgpu::PipelineCompilationOptions::default(),
            },
            fragment: Some(wgpu::FragmentState {
                module: &shader,
                entry_point: Some("fs_mesh"),
                targets: &[Some(wgpu::ColorTargetState {
                    format: wgpu::TextureFormat::Rgba8UnormSrgb,
                    blend: Some(wgpu::BlendState::REPLACE),
                    write_mask: wgpu::ColorWrites::ALL,
                })],
                compilation_options: wgpu::PipelineCompilationOptions::default(),
            }),
            primitive: wgpu::PrimitiveState {
                topology: wgpu::PrimitiveTopology::TriangleList,
                front_face: wgpu::FrontFace::Ccw,
                cull_mode: Some(wgpu::Face::Back),
                ..Default::default()
            },
            depth_stencil: Some(wgpu::DepthStencilState {
                format: wgpu::TextureFormat::Depth32Float,
                depth_write_enabled: true,
                depth_compare: wgpu::CompareFunction::Less,
                stencil: wgpu::StencilState::default(),
                bias: wgpu::DepthBiasState::default(),
            }),
            multisample: msaa_state,
            multiview: None,
            cache: None,
        });

        let line_pipeline = device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: Some("Line Pipeline"),
            layout: Some(&pipeline_layout),
            vertex: wgpu::VertexState {
                module: &shader,
                entry_point: Some("vs_line"),
                buffers: &[wgpu::VertexBufferLayout {
                    array_stride: std::mem::size_of::<LineVertex>() as wgpu::BufferAddress,
                    step_mode: wgpu::VertexStepMode::Vertex,
                    attributes: &wgpu::vertex_attr_array![0 => Float32x3, 1 => Float32x4],
                }],
                compilation_options: wgpu::PipelineCompilationOptions::default(),
            },
            fragment: Some(wgpu::FragmentState {
                module: &shader,
                entry_point: Some("fs_line"),
                targets: &[Some(wgpu::ColorTargetState {
                    format: wgpu::TextureFormat::Rgba8UnormSrgb,
                    blend: Some(wgpu::BlendState::ALPHA_BLENDING),
                    write_mask: wgpu::ColorWrites::ALL,
                })],
                compilation_options: wgpu::PipelineCompilationOptions::default(),
            }),
            primitive: wgpu::PrimitiveState {
                topology: wgpu::PrimitiveTopology::LineList,
                ..Default::default()
            },
            depth_stencil: Some(wgpu::DepthStencilState {
                format: wgpu::TextureFormat::Depth32Float,
                depth_write_enabled: true,
                depth_compare: wgpu::CompareFunction::LessEqual,
                stencil: wgpu::StencilState::default(),
                bias: wgpu::DepthBiasState {
                    constant: -2,
                    slope_scale: -1.0,
                    clamp: 0.0,
                },
            }),
            multisample: msaa_state,
            multiview: None,
            cache: None,
        });

        let (color_tex, color_view, msaa_color_view, depth_view, readback_bufs, padded_bytes_per_row) =
            Self::create_targets(&device, w, h);

        let base_color = [0.96, 0.62, 0.50, 1.0];
        let clear_color = [0.07, 0.06, 0.06, 1.0];
        let (grid_buf, grid_vertex_count) =
            Self::build_grid_buffer(&device, 220.0, 220.0, base_color, clear_color);

        Ok(Self {
            device,
            queue,
            mesh_pipeline,
            ribbon_pipeline,
            line_pipeline,
            camera_buf,
            camera_bind_group,
            muted_camera_buf,
            muted_camera_bind_group,
            width: w,
            height: h,
            color_tex,
            color_view,
            msaa_color_view,
            depth_view,
            readback_bufs,
            readback_slot: 0,
            pending_readback: None,
            padded_bytes_per_row,
            yaw: -0.68,
            pitch: 0.58,
            zoom: 1.0,
            plate_w: 220.0,
            plate_d: 220.0,
            mode: ViewMode::EditSolid,
            max_visible_layer: 0,
            base_color,
            clear_color,
            grid_buf,
            grid_vertex_count,
            grid_dirty: false,
            mesh_buf: None,
            mesh_vertex_count: 0,
            wire_buf: None,
            wire_vertex_count: 0,
            pending_wire_verts: None,
            mesh_scale: 1.0,
            mesh_rot_z_rad: 0.0,
            gcode_buf: None,
            gcode_layer_ends: Vec::new(),
            gcode_travel_buf: None,
            gcode_travel_layer_ends: Vec::new(),
        })
    }

    fn create_targets(
        device: &wgpu::Device,
        w: u32,
        h: u32,
    ) -> (
        wgpu::Texture,
        wgpu::TextureView,
        wgpu::TextureView,
        wgpu::TextureView,
        [wgpu::Buffer; 2],
        u32,
    ) {
        let color_tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("Color Resolve Target"),
            size: wgpu::Extent3d {
                width: w,
                height: h,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 1,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba8UnormSrgb,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT | wgpu::TextureUsages::COPY_SRC,
            view_formats: &[],
        });
        let color_view = color_tex.create_view(&wgpu::TextureViewDescriptor::default());

        let msaa_color_tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("Color MSAA 4x Target"),
            size: wgpu::Extent3d {
                width: w,
                height: h,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 4,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Rgba8UnormSrgb,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            view_formats: &[],
        });
        let msaa_color_view = msaa_color_tex.create_view(&wgpu::TextureViewDescriptor::default());

        let depth_tex = device.create_texture(&wgpu::TextureDescriptor {
            label: Some("Depth32Float MSAA 4x Target"),
            size: wgpu::Extent3d {
                width: w,
                height: h,
                depth_or_array_layers: 1,
            },
            mip_level_count: 1,
            sample_count: 4,
            dimension: wgpu::TextureDimension::D2,
            format: wgpu::TextureFormat::Depth32Float,
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            view_formats: &[],
        });
        let depth_view = depth_tex.create_view(&wgpu::TextureViewDescriptor::default());

        let unpadded = w * 4;
        let align = wgpu::COPY_BYTES_PER_ROW_ALIGNMENT;
        let padded = unpadded.div_ceil(align) * align;
        let buf_size = (padded * h) as u64;
        let readback_bufs = [
            device.create_buffer(&wgpu::BufferDescriptor {
                label: Some("Readback Buffer 0"),
                size: buf_size,
                usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
                mapped_at_creation: false,
            }),
            device.create_buffer(&wgpu::BufferDescriptor {
                label: Some("Readback Buffer 1"),
                size: buf_size,
                usage: wgpu::BufferUsages::COPY_DST | wgpu::BufferUsages::MAP_READ,
                mapped_at_creation: false,
            }),
        ];

        (color_tex, color_view, msaa_color_view, depth_view, readback_bufs, padded)
    }

    fn build_grid_buffer(
        device: &wgpu::Device,
        plate_w: f32,
        plate_d: f32,
        base_color: [f32; 4],
        clear_color: [f64; 4],
    ) -> (wgpu::Buffer, u32) {
        let hw = plate_w * 0.5;
        let hd = plate_d * 0.5;
        // Derive subtle theme-aligned grid and plate border colors from background + accent.
        let cr = clear_color[0] as f32;
        let cg = clear_color[1] as f32;
        let cb = clear_color[2] as f32;
        let bg_lum = 0.2126 * cr + 0.7152 * cg + 0.0722 * cb;
        let (grid_col, border_col) = if bg_lum < 0.25 {
            (
                [
                    (cr + 0.06 + base_color[0] * 0.08).clamp(0.0, 1.0),
                    (cg + 0.06 + base_color[1] * 0.08).clamp(0.0, 1.0),
                    (cb + 0.06 + base_color[2] * 0.08).clamp(0.0, 1.0),
                    0.55,
                ],
                [
                    (cr + 0.18 + base_color[0] * 0.22).clamp(0.0, 1.0),
                    (cg + 0.18 + base_color[1] * 0.22).clamp(0.0, 1.0),
                    (cb + 0.18 + base_color[2] * 0.22).clamp(0.0, 1.0),
                    0.90,
                ],
            )
        } else {
            (
                [
                    (cr * 0.78 + base_color[0] * 0.08).clamp(0.0, 1.0),
                    (cg * 0.78 + base_color[1] * 0.08).clamp(0.0, 1.0),
                    (cb * 0.78 + base_color[2] * 0.08).clamp(0.0, 1.0),
                    0.45,
                ],
                [
                    (cr * 0.45 + base_color[0] * 0.25).clamp(0.0, 1.0),
                    (cg * 0.45 + base_color[1] * 0.25).clamp(0.0, 1.0),
                    (cb * 0.45 + base_color[2] * 0.25).clamp(0.0, 1.0),
                    0.85,
                ],
            )
        };
        let mut verts = Vec::with_capacity(64);

        let steps = 10;
        for i in 0..=steps {
            let f = i as f32 / steps as f32;
            let x = -hw + plate_w * f;
            let y = -hd + plate_d * f;
            let c = if i == 0 || i == steps { border_col } else { grid_col };
            verts.push(LineVertex { pos: [x, -hd, 0.0], color: c });
            verts.push(LineVertex { pos: [x, hd, 0.0], color: c });
            verts.push(LineVertex { pos: [-hw, y, 0.0], color: c });
            verts.push(LineVertex { pos: [hw, y, 0.0], color: c });
        }

        // Origin triad
        verts.push(LineVertex { pos: [-hw, -hd, 0.0], color: [1.0, 0.32, 0.32, 1.0] });
        verts.push(LineVertex { pos: [-hw + 30.0, -hd, 0.0], color: [1.0, 0.32, 0.32, 1.0] });
        verts.push(LineVertex { pos: [-hw, -hd, 0.0], color: [0.32, 0.95, 0.52, 1.0] });
        verts.push(LineVertex { pos: [-hw, -hd + 30.0, 0.0], color: [0.32, 0.95, 0.52, 1.0] });
        verts.push(LineVertex { pos: [-hw, -hd, 0.0], color: [0.35, 0.72, 1.0, 1.0] });
        verts.push(LineVertex { pos: [-hw, -hd, 30.0], color: [0.35, 0.72, 1.0, 1.0] });

        let buf = device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("Build Plate Grid"),
            contents: bytemuck::cast_slice(&verts),
            usage: wgpu::BufferUsages::VERTEX,
        });
        (buf, verts.len() as u32)
    }

    pub fn set_camera(&mut self, yaw: f32, pitch: f32, zoom: f32, width: u32, height: u32) {
        self.yaw = yaw;
        self.pitch = pitch.clamp(0.12, 1.45);
        self.zoom = zoom.clamp(0.25, 8.0);
        // Align width to 64 px (256 bytes RGBA) for fast zero-loop bulk readback memcpy.
        let nw = (width.max(1).div_ceil(64) * 64).min(2048);
        let nh = height.max(1).min(1280);
        if nw != self.width || nh != self.height {
            self.width = nw;
            self.height = nh;
            let (ct, cv, mcv, dv, rbs, pbr) = Self::create_targets(&self.device, nw, nh);
            self.color_tex = ct;
            self.color_view = cv;
            self.msaa_color_view = mcv;
            self.depth_view = dv;
            self.readback_bufs = rbs;
            self.readback_slot = 0;
            self.pending_readback = None;
            self.padded_bytes_per_row = pbr;
        }
    }

    pub fn set_view_mode(&mut self, mode: ViewMode, max_visible_layer: usize) {
        self.mode = mode;
        self.max_visible_layer = max_visible_layer;
    }

    pub fn set_plate_size(&mut self, plate_w: f32, plate_d: f32) {
        let nw = plate_w.max(10.0);
        let nd = plate_d.max(10.0);
        if (nw - self.plate_w).abs() > 0.01 || (nd - self.plate_d).abs() > 0.01 {
            self.plate_w = nw;
            self.plate_d = nd;
            self.grid_dirty = true;
        }
    }

    pub fn set_base_color(&mut self, r: f32, g: f32, b: f32, a: f32) {
        let next = [srgb_to_linear(r), srgb_to_linear(g), srgb_to_linear(b), a];
        if next != self.base_color {
            self.base_color = next;
            self.grid_dirty = true;
        }
    }

    pub fn set_clear_color(&mut self, r: f64, g: f64, b: f64, a: f64) {
        let next = [
            srgb_to_linear(r as f32) as f64,
            srgb_to_linear(g as f32) as f64,
            srgb_to_linear(b as f32) as f64,
            a,
        ];
        if next != self.clear_color {
            self.clear_color = next;
            self.grid_dirty = true;
        }
    }

    pub fn set_mesh_transform(&mut self, scale: f32, rot_z_deg: f32) {
        self.mesh_scale = scale.clamp(0.05, 10.0);
        self.mesh_rot_z_rad = rot_z_deg.to_radians();
    }

    /// Parses a binary STL and uploads vertices directly to GPU VRAM once.
    pub fn load_stl_binary(&mut self, bytes: &[u8]) -> Result<usize, String> {
        if bytes.len() < 84 {
            return Err("STL buffer too small".to_string());
        }
        let tri_count = u32::from_le_bytes(bytes[80..84].try_into().unwrap()) as usize;
        let expected = 84 + tri_count * 50;
        if bytes.len() < expected {
            return Err(format!("STL truncated: expected {expected} bytes, got {}", bytes.len()));
        }

        let mut verts = Vec::with_capacity(tri_count * 3);
        let mut min_v = Vec3::splat(f32::INFINITY);
        let mut max_v = Vec3::splat(f32::NEG_INFINITY);

        let read_vec3 = |offset: usize| -> Vec3 {
            let x = f32::from_le_bytes(bytes[offset..offset + 4].try_into().unwrap());
            let y = f32::from_le_bytes(bytes[offset + 4..offset + 8].try_into().unwrap());
            let z = f32::from_le_bytes(bytes[offset + 8..offset + 12].try_into().unwrap());
            Vec3::new(x, y, z)
        };

        for i in 0..tri_count {
            let base = 84 + i * 50;
            let a = read_vec3(base + 12);
            let b = read_vec3(base + 24);
            let c = read_vec3(base + 36);
            let n = (b - a).cross(c - a);
            let nlen = n.length();
            if nlen <= 1e-8 {
                continue;
            }
            let normal = (n / nlen).to_array();
            min_v = min_v.min(a).min(b).min(c);
            max_v = max_v.max(a).max(b).max(c);
            verts.push(MeshVertex { pos: a.to_array(), normal });
            verts.push(MeshVertex { pos: b.to_array(), normal });
            verts.push(MeshVertex { pos: c.to_array(), normal });
        }

        if verts.is_empty() {
            return Err("STL contains no valid triangles".to_string());
        }

        // Center XY on plate origin, rest bottom flush at Z = 0
        let shift = Vec3::new((min_v.x + max_v.x) * 0.5, (min_v.y + max_v.y) * 0.5, min_v.z);
        for v in &mut verts {
            v.pos[0] -= shift.x;
            v.pos[1] -= shift.y;
            v.pos[2] -= shift.z;
        }

        let buf = self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
            label: Some("STL GPU Vertex Buffer"),
            contents: bytemuck::cast_slice(&verts),
            usage: wgpu::BufferUsages::VERTEX,
        });
        let tri_total = verts.len() / 3;
        self.mesh_vertex_count = verts.len() as u32;
        self.mesh_buf = Some(buf);
        // Defer expensive edge HashMap construction until Wireframe mode is actually viewed.
        self.wire_buf = None;
        self.wire_vertex_count = 0;
        self.pending_wire_verts = Some(verts);
        Ok(tri_total)
    }

    fn ensure_wireframe_built(&mut self) {
        if self.wire_buf.is_some() {
            return;
        }
        let Some(verts) = self.pending_wire_verts.take() else {
            return;
        };
        // Build hardware Z-buffered CAD feature wireframe edges (captures ridges, bevels, and corners)
        use rustc_hash::FxHashMap;
        let high_poly = (verts.len() / 3) > 4000;
        let crease_cos: f32 = if high_poly { 0.9985 } else { 0.9999 };
        let q = |p: [f32; 3]| -> (i32, i32, i32) {
            (
                (p[0] * 1000.0).round() as i32,
                (p[1] * 1000.0).round() as i32,
                (p[2] * 1000.0).round() as i32,
            )
        };
        let mut edge_map: FxHashMap<((i32, i32, i32), (i32, i32, i32)), ([f32; 3], [f32; 3], [f32; 3], u32, bool)> =
            FxHashMap::with_capacity_and_hasher(verts.len(), Default::default());
        let wire_col = [
            srgb_to_linear(self.base_color[0].powf(1.0 / 2.2).clamp(0.0, 1.0)),
            srgb_to_linear(self.base_color[1].powf(1.0 / 2.2).clamp(0.0, 1.0)),
            srgb_to_linear(self.base_color[2].powf(1.0 / 2.2).clamp(0.0, 1.0)),
            1.0,
        ];

        for tri in verts.chunks_exact(3) {
            let n = tri[0].normal;
            for (pa, pb) in [(tri[0].pos, tri[1].pos), (tri[1].pos, tri[2].pos), (tri[2].pos, tri[0].pos)] {
                let qa = q(pa);
                let qb = q(pb);
                if qa == qb {
                    continue;
                }
                let key = if qa <= qb { (qa, qb) } else { (qb, qa) };
                edge_map
                    .entry(key)
                    .and_modify(|e| {
                        e.3 += 1;
                        let dot = e.2[0] * n[0] + e.2[1] * n[1] + e.2[2] * n[2];
                        if dot < crease_cos {
                            e.4 = true;
                        }
                    })
                    .or_insert((pa, pb, n, 1, false));
            }
        }
        let mut wire_verts = Vec::with_capacity(edge_map.len() / 2);
        for (_, (pa, pb, _, count, keep)) in edge_map {
            if keep || count == 1 {
                wire_verts.push(LineVertex { pos: pa, color: wire_col });
                wire_verts.push(LineVertex { pos: pb, color: wire_col });
            }
        }
        if !wire_verts.is_empty() {
            let wbuf = self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
                label: Some("STL GPU Wireframe Buffer"),
                contents: bytemuck::cast_slice(&wire_verts),
                usage: wgpu::BufferUsages::VERTEX,
            });
            self.wire_vertex_count = wire_verts.len() as u32;
            self.wire_buf = Some(wbuf);
        }
    }

    /// Uploads pre-parsed G-code segments as compact 24-byte GPU instances
    /// (`RibbonInstance { p0, p1 }`), expanded into solid 3D ribbons in `vs_ribbon`.
    pub fn load_gcode_segments(&mut self, vertices: &[LineVertex], layer_ends: &[u32]) {
        if vertices.is_empty() || layer_ends.is_empty() {
            self.gcode_buf = None;
            self.gcode_layer_ends.clear();
            self.gcode_travel_buf = None;
            self.gcode_travel_layer_ends.clear();
            return;
        }

        let mut ribbon_segs: Vec<RibbonInstance> = Vec::with_capacity(vertices.len() / 2);
        let mut travel_verts = Vec::new();
        let mut ribbon_ends = Vec::with_capacity(layer_ends.len());
        let mut travel_ends = Vec::with_capacity(layer_ends.len());

        let mut start_v = 0usize;
        for &end_v_u32 in layer_ends {
            let end_v = (end_v_u32 as usize).min(vertices.len());
            let slice = &vertices[start_v..end_v];
            for pair in slice.chunks_exact(2) {
                let p0 = Vec3::from_array(pair[0].pos);
                let p1 = Vec3::from_array(pair[1].pos);
                let col = pair[0].color;
                // Travel moves are identified by alpha < 0.9
                if col[3] < 0.9 {
                    travel_verts.push(LineVertex {
                        pos: pair[0].pos,
                        color: [
                            srgb_to_linear(col[0]),
                            srgb_to_linear(col[1]),
                            srgb_to_linear(col[2]),
                            col[3],
                        ],
                    });
                    travel_verts.push(LineVertex {
                        pos: pair[1].pos,
                        color: [
                            srgb_to_linear(col[0]),
                            srgb_to_linear(col[1]),
                            srgb_to_linear(col[2]),
                            col[3],
                        ],
                    });
                    continue;
                }

                if (p1 - p0).length_squared() < 1e-8 {
                    continue;
                }
                ribbon_segs.push(RibbonInstance {
                    p0: pair[0].pos,
                    p1: pair[1].pos,
                });
            }
            ribbon_ends.push(ribbon_segs.len() as u32);
            travel_ends.push(travel_verts.len() as u32);
            start_v = end_v;
        }

        if !ribbon_segs.is_empty() {
            let buf = self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
                label: Some("G-Code Instanced Ribbon Buffer"),
                contents: bytemuck::cast_slice(&ribbon_segs),
                usage: wgpu::BufferUsages::VERTEX,
            });
            self.gcode_buf = Some(buf);
            self.gcode_layer_ends = ribbon_ends;
        } else {
            self.gcode_buf = None;
            self.gcode_layer_ends.clear();
        }

        if !travel_verts.is_empty() {
            let tbuf = self.device.create_buffer_init(&wgpu::util::BufferInitDescriptor {
                label: Some("G-Code GPU Travel Buffer"),
                contents: bytemuck::cast_slice(&travel_verts),
                usage: wgpu::BufferUsages::VERTEX,
            });
            self.gcode_travel_buf = Some(tbuf);
            self.gcode_travel_layer_ends = travel_ends;
        } else {
            self.gcode_travel_buf = None;
            self.gcode_travel_layer_ends.clear();
        }

        self.max_visible_layer = layer_ends.len().saturating_sub(1);
    }

    fn compute_mvp(&self, apply_mesh_xform: bool) -> Mat4 {
        let max_dim = self.plate_w.max(self.plate_d);
        let dist = (max_dim * 1.45) / self.zoom;
        let y = -self.yaw;
        let eye = Vec3::new(
            y.sin() * self.pitch.cos() * dist,
            -y.cos() * self.pitch.cos() * dist,
            self.pitch.sin() * dist + 18.0,
        );
        let target = Vec3::new(0.0, 0.0, 14.0);
        let view = Mat4::look_at_rh(eye, target, Vec3::Z);
        let aspect = self.width as f32 / self.height as f32;
        let proj = Mat4::perspective_rh(42.0_f32.to_radians(), aspect, 1.0, 2000.0);
        let model = if apply_mesh_xform {
            Mat4::from_rotation_z(self.mesh_rot_z_rad) * Mat4::from_scale(Vec3::splat(self.mesh_scale))
        } else {
            Mat4::IDENTITY
        };
        proj * view * model
    }

    pub fn render_rgba(&mut self) -> Result<Vec<u8>, String> {
        let mut out = Vec::new();
        self.render_rgba_into(&mut out)?;
        Ok(out)
    }

    pub fn render_rgba_into(&mut self, out: &mut Vec<u8>) -> Result<(), String> {
        let grid_mvp = self.compute_mvp(false);
        let uniform = CameraUniform {
            mvp: grid_mvp.to_cols_array_2d(),
            key_light: [-0.35, -0.55, 0.76, 0.0],
            fill_light: [0.55, 0.45, 0.25, 0.0],
            base_color: self.base_color,
        };
        self.queue.write_buffer(&self.camera_buf, 0, bytemuck::bytes_of(&uniform));
        let mut muted_uniform = uniform;
        muted_uniform.base_color = [
            uniform.base_color[0] * 0.62,
            uniform.base_color[1] * 0.62,
            uniform.base_color[2] * 0.62,
            uniform.base_color[3],
        ];
        self.queue.write_buffer(&self.muted_camera_buf, 0, bytemuck::bytes_of(&muted_uniform));

        if self.grid_dirty {
            let (gbuf, gcnt) = Self::build_grid_buffer(
                &self.device,
                self.plate_w,
                self.plate_d,
                self.base_color,
                self.clear_color,
            );
            self.grid_buf = gbuf;
            self.grid_vertex_count = gcnt;
            self.grid_dirty = false;
        }
        if matches!(self.mode, ViewMode::EditWireframe) {
            self.ensure_wireframe_built();
        }
        let mut encoder = self.device.create_command_encoder(&wgpu::CommandEncoderDescriptor {
            label: Some("RoamForge Frame Encoder"),
        });

        {
            let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: Some("RoamForge Main Pass"),
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &self.msaa_color_view,
                    resolve_target: Some(&self.color_view),
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Clear(wgpu::Color {
                            r: self.clear_color[0],
                            g: self.clear_color[1],
                            b: self.clear_color[2],
                            a: self.clear_color[3],
                        }),
                        store: wgpu::StoreOp::Store,
                    },
                })],
                depth_stencil_attachment: Some(wgpu::RenderPassDepthStencilAttachment {
                    view: &self.depth_view,
                    depth_ops: Some(wgpu::Operations {
                        load: wgpu::LoadOp::Clear(1.0),
                        store: wgpu::StoreOp::Store,
                    }),
                    stencil_ops: None,
                }),
                occlusion_query_set: None,
                timestamp_writes: None,
            });

            pass.set_bind_group(0, &self.camera_bind_group, &[]);

            // 1. Build plate grid + origin triad
            pass.set_pipeline(&self.line_pipeline);
            pass.set_vertex_buffer(0, self.grid_buf.slice(..));
            pass.draw(0..self.grid_vertex_count, 0..1);

            // 2. Active scene content (hardware Z-buffered on GPU)
            match self.mode {
                ViewMode::EditSolid => {
                    if let Some(ref mbuf) = self.mesh_buf {
                        pass.set_pipeline(&self.mesh_pipeline);
                        pass.set_vertex_buffer(0, mbuf.slice(..));
                        pass.draw(0..self.mesh_vertex_count, 0..1);
                    }
                }
                ViewMode::EditWireframe => {
                    if let Some(ref wbuf) = self.wire_buf {
                        pass.set_pipeline(&self.line_pipeline);
                        pass.set_vertex_buffer(0, wbuf.slice(..));
                        pass.draw(0..self.wire_vertex_count, 0..1);
                    }
                }
                ViewMode::PreviewGcode => {
                    if let Some(ref gbuf) = self.gcode_buf {
                        let last_idx = self.gcode_layer_ends.len().saturating_sub(1);
                        let limit = self.max_visible_layer.min(last_idx);
                        if let Some(&end_s) = self.gcode_layer_ends.get(limit) {
                            if end_s > 0 {
                                let lower_end = if limit > 0 {
                                    self.gcode_layer_ends.get(limit - 1).copied().unwrap_or(0)
                                } else {
                                    0
                                };
                                pass.set_pipeline(&self.ribbon_pipeline);
                                pass.set_vertex_buffer(0, gbuf.slice(..));
                                if lower_end > 0 {
                                    pass.set_bind_group(0, &self.muted_camera_bind_group, &[]);
                                    pass.draw(0..18, 0..lower_end);
                                }
                                if end_s > lower_end {
                                    pass.set_bind_group(0, &self.camera_bind_group, &[]);
                                    pass.draw(0..18, lower_end..end_s);
                                }
                            }
                        }
                    }
                    if let Some(ref tbuf) = self.gcode_travel_buf {
                        if let Some(&end_v) = self
                            .gcode_travel_layer_ends
                            .get(self.max_visible_layer.min(self.gcode_travel_layer_ends.len().saturating_sub(1)))
                        {
                            if end_v > 0 {
                                pass.set_pipeline(&self.line_pipeline);
                                pass.set_vertex_buffer(0, tbuf.slice(..));
                                pass.draw(0..end_v, 0..1);
                            }
                        }
                    }
                }
            }
        }

        let cur_slot = self.readback_slot;
        self.readback_slot = (self.readback_slot + 1) & 1;

        encoder.copy_texture_to_buffer(
            wgpu::TexelCopyTextureInfo {
                texture: &self.color_tex,
                mip_level: 0,
                origin: wgpu::Origin3d::ZERO,
                aspect: wgpu::TextureAspect::All,
            },
            wgpu::TexelCopyBufferInfo {
                buffer: &self.readback_bufs[cur_slot],
                layout: wgpu::TexelCopyBufferLayout {
                    offset: 0,
                    bytes_per_row: Some(self.padded_bytes_per_row),
                    rows_per_image: Some(self.height),
                },
            },
            wgpu::Extent3d {
                width: self.width,
                height: self.height,
                depth_or_array_layers: 1,
            },
        );

        self.queue.submit(std::iter::once(encoder.finish()));

        // Double-buffered readback: start async map on the just-submitted buffer,
        // and read back the previous buffer (if any) so GPU render & CPU copy overlap.
        let (tx_cur, rx_cur) = std::sync::mpsc::channel();
        self.readback_bufs[cur_slot].slice(..).map_async(wgpu::MapMode::Read, move |res| {
            let _ = tx_cur.send(res);
        });

        let (read_slot, rx) = match self.pending_readback.replace((cur_slot, rx_cur)) {
            Some(prev) => prev,
            None => {
                // First frame after init/resize: read immediately so there's never a blank frame.
                let (_, r) = self.pending_readback.take().unwrap();
                (cur_slot, r)
            }
        };

        let slice = self.readback_bufs[read_slot].slice(..);
        self.device.poll(wgpu::Maintain::Wait);
        rx.recv()
            .map_err(|_| "Readback channel closed".to_string())?
            .map_err(|e| format!("Failed to map readback buffer: {e}"))?;

        let mapped = slice.get_mapped_range();
        let unpadded = (self.width * 4) as usize;
        let padded = self.padded_bytes_per_row as usize;
        let total = unpadded * self.height as usize;
        if out.len() != total {
            out.resize(total, 0);
        }
        if padded == unpadded {
            out.copy_from_slice(&mapped[..total]);
        } else {
            for row in 0..self.height as usize {
                let src = &mapped[row * padded..row * padded + unpadded];
                let dst = &mut out[row * unpadded..(row + 1) * unpadded];
                dst.copy_from_slice(src);
            }
        }
        drop(mapped);
        self.readback_bufs[read_slot].unmap();
        Ok(())
    }

    /// Reads back the last submitted async buffer if one is still pending
    /// (ensures the exact final frame lands immediately when dragging stops).
    pub fn flush_pending_readback(&mut self, out: &mut Vec<u8>) -> Result<bool, String> {
        let Some((read_slot, rx)) = self.pending_readback.take() else {
            return Ok(false);
        };
        let slice = self.readback_bufs[read_slot].slice(..);
        self.device.poll(wgpu::Maintain::Wait);
        rx.recv()
            .map_err(|_| "Readback channel closed".to_string())?
            .map_err(|e| format!("Failed to map readback buffer: {e}"))?;

        let mapped = slice.get_mapped_range();
        let unpadded = (self.width * 4) as usize;
        let padded = self.padded_bytes_per_row as usize;
        let total = unpadded * self.height as usize;
        if out.len() != total {
            out.resize(total, 0);
        }
        if padded == unpadded {
            out.copy_from_slice(&mapped[..total]);
        } else {
            for row in 0..self.height as usize {
                let src = &mapped[row * padded..row * padded + unpadded];
                let dst = &mut out[row * unpadded..(row + 1) * unpadded];
                dst.copy_from_slice(src);
            }
        }
        drop(mapped);
        self.readback_bufs[read_slot].unmap();
        Ok(true)
    }
}

fn srgb_to_linear(c: f32) -> f32 {
    if c <= 0.04045 {
        c / 12.92
    } else {
        ((c + 0.055) / 1.055).powf(2.4)
    }
}

// ---------- C-ABI Exports for Flutter dart:ffi ----------

#[no_mangle]
pub extern "C" fn rf_renderer_new(width: u32, height: u32) -> *mut c_void {
    match RoamForgeRenderer::new(width, height) {
        Ok(r) => Box::into_raw(Box::new(r)) as *mut c_void,
        Err(_) => std::ptr::null_mut(),
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_renderer_free(ptr: *mut c_void) {
    if !ptr.is_null() {
        drop(Box::from_raw(ptr as *mut RoamForgeRenderer));
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_renderer_set_camera(
    ptr: *mut c_void,
    yaw: f32,
    pitch: f32,
    zoom: f32,
    width: u32,
    height: u32,
) {
    if let Some(r) = (ptr as *mut RoamForgeRenderer).as_mut() {
        r.set_camera(yaw, pitch, zoom, width, height);
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_renderer_set_view_mode(
    ptr: *mut c_void,
    mode: u32,
    max_visible_layer: u32,
) {
    if let Some(r) = (ptr as *mut RoamForgeRenderer).as_mut() {
        let vm = match mode {
            1 => ViewMode::EditWireframe,
            2 => ViewMode::PreviewGcode,
            _ => ViewMode::EditSolid,
        };
        r.set_view_mode(vm, max_visible_layer as usize);
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_renderer_load_stl(
    ptr: *mut c_void,
    data: *const u8,
    len: usize,
) -> i32 {
    if ptr.is_null() || data.is_null() || len == 0 {
        return -1;
    }
    let r = &mut *(ptr as *mut RoamForgeRenderer);
    let slice = std::slice::from_raw_parts(data, len);
    match r.load_stl_binary(slice) {
        Ok(tris) => tris as i32,
        Err(_) => -2,
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_renderer_set_base_color(
    ptr: *mut c_void,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
) {
    if let Some(ren) = (ptr as *mut RoamForgeRenderer).as_mut() {
        ren.set_base_color(r, g, b, a);
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_renderer_set_clear_color(
    ptr: *mut c_void,
    r: f32,
    g: f32,
    b: f32,
    a: f32,
) {
    if let Some(ren) = (ptr as *mut RoamForgeRenderer).as_mut() {
        ren.set_clear_color(r as f64, g as f64, b as f64, a as f64);
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_renderer_set_mesh_transform(
    ptr: *mut c_void,
    scale: f32,
    rot_z_deg: f32,
) {
    if let Some(ren) = (ptr as *mut RoamForgeRenderer).as_mut() {
        ren.set_mesh_transform(scale, rot_z_deg);
    }
}

/// Uploads flat G-code line segments: each segment is 7 f32s per vertex
/// `[x, y, z, r, g, b, a]`, with `layer_ends` containing cumulative vertex counts.
#[no_mangle]
pub unsafe extern "C" fn rf_renderer_load_gcode(
    ptr: *mut c_void,
    verts: *const f32,
    vertex_count: usize,
    layer_ends: *const u32,
    layer_count: usize,
) -> i32 {
    if ptr.is_null() {
        return -1;
    }
    let r = &mut *(ptr as *mut RoamForgeRenderer);
    if verts.is_null() || vertex_count == 0 || layer_ends.is_null() || layer_count == 0 {
        r.load_gcode_segments(&[], &[]);
        return 0;
    }
    let raw = std::slice::from_raw_parts(verts, vertex_count * 7);
    let ends = std::slice::from_raw_parts(layer_ends, layer_count);
    let mut packed = Vec::with_capacity(vertex_count);
    for i in 0..vertex_count {
        let j = i * 7;
        packed.push(LineVertex {
            pos: [raw[j], raw[j + 1], raw[j + 2]],
            color: [raw[j + 3], raw[j + 4], raw[j + 5], raw[j + 6]],
        });
    }
    r.load_gcode_segments(&packed, ends);
    layer_count as i32
}

#[no_mangle]
pub unsafe extern "C" fn rf_renderer_render(
    ptr: *mut c_void,
    out_rgba: *mut u8,
    out_len: usize,
) -> i32 {
    if ptr.is_null() || out_rgba.is_null() {
        return -1;
    }
    let r = &mut *(ptr as *mut RoamForgeRenderer);
    let expected = (r.width * r.height * 4) as usize;
    if out_len < expected {
        return -2;
    }
    match r.render_rgba() {
        Ok(buf) => {
            std::ptr::copy_nonoverlapping(buf.as_ptr(), out_rgba, expected);
            0
        }
        Err(_) => -3,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn renders_official_3dbenchy_on_gpu() {
        let benchy_path = concat!(env!("CARGO_MANIFEST_DIR"), "/../../assets/models/3dbenchy.stl");
        let bytes = std::fs::read(benchy_path).expect("read 3dbenchy.stl");
        let mut r = RoamForgeRenderer::new(640, 360).expect("init wgpu renderer");
        let tris = r.load_stl_binary(&bytes).expect("load 3dbenchy STL");
        assert!(tris > 200_000, "expected official 3DBenchy, got {tris} tris");

        let t0 = std::time::Instant::now();
        let rgba = r.render_rgba().expect("render frame on GPU");
        let ms = t0.elapsed().as_secs_f64() * 1000.0;
        assert_eq!(rgba.len(), 640 * 360 * 4);
        assert!(rgba.iter().any(|&b| b > 40), "frame should contain lit pixels");
        println!("Rendered official 3DBenchy ({tris} tris) via wgpu in {ms:.2} ms");
    }
}

// ---------- Async Non-Blocking GPU Worker Thread (Zero UI Thread Stalls) ----------

use std::sync::{Arc, Condvar, Mutex};
use std::thread::{self, JoinHandle};

enum WorkerCmd {
    LoadStl(Vec<u8>),
    LoadGcode(Vec<LineVertex>, Vec<u32>),
    SetPlateSize(f32, f32),
}

struct SharedState {
    shutdown: bool,
    dirty: bool,
    yaw: f32,
    pitch: f32,
    zoom: f32,
    width: u32,
    height: u32,
    mode: ViewMode,
    max_layer: usize,
    base_color: [f32; 4],
    clear_color: [f64; 4],
    mesh_scale: f32,
    mesh_rot_z_deg: f32,
    cmds: Vec<WorkerCmd>,
    // Triple-buffered latest completed frame
    frame_id: u64,
    frame_w: u32,
    frame_h: u32,
    frame_rgba: Vec<u8>,
}

pub struct AsyncWgpuRenderer {
    shared: Arc<(Mutex<SharedState>, Condvar)>,
    thread: Option<JoinHandle<()>>,
    last_polled_id: u64,
}

impl AsyncWgpuRenderer {
    pub fn new(width: u32, height: u32) -> Self {
        let state = SharedState {
            shutdown: false,
            dirty: true,
            yaw: -0.68,
            pitch: 0.58,
            zoom: 1.0,
            width: width.max(1),
            height: height.max(1),
            mode: ViewMode::EditSolid,
            max_layer: 0,
            base_color: [0.96, 0.62, 0.50, 1.0],
            clear_color: [0.07, 0.06, 0.06, 1.0],
            mesh_scale: 1.0,
            mesh_rot_z_deg: 0.0,
            cmds: Vec::new(),
            frame_id: 0,
            frame_w: 0,
            frame_h: 0,
            frame_rgba: Vec::new(),
        };
        let shared = Arc::new((Mutex::new(state), Condvar::new()));
        let bg = Arc::clone(&shared);

        let handle = thread::spawn(move || {
            let mut renderer = match RoamForgeRenderer::new(width.max(1), height.max(1)) {
                Ok(r) => r,
                Err(_) => return,
            };
            let mut worker_buf = Vec::<u8>::new();
            let mut last_rendered_key: Option<(u32, u32, u32, u32, u32, u32, u32, u32, u32)> = None;

            loop {
                let (yaw, pitch, zoom, w, h, mode, max_layer, bc, cc, ms, mr, cmds) = {
                    let (lock, cv) = &*bg;
                    let mut st = lock.lock().unwrap();
                    while !st.dirty && st.cmds.is_empty() && !st.shutdown {
                        st = cv.wait(st).unwrap();
                    }
                    if st.shutdown {
                        break;
                    }
                    st.dirty = false;
                    let cmds = std::mem::take(&mut st.cmds);
                    (
                        st.yaw,
                        st.pitch,
                        st.zoom,
                        st.width,
                        st.height,
                        st.mode,
                        st.max_layer,
                        st.base_color,
                        st.clear_color,
                        st.mesh_scale,
                        st.mesh_rot_z_deg,
                        cmds,
                    )
                };

                let had_cmds = !cmds.is_empty();
                for cmd in cmds {
                    match cmd {
                        WorkerCmd::LoadStl(bytes) => {
                            let _ = renderer.load_stl_binary(&bytes);
                        }
                        WorkerCmd::LoadGcode(verts, ends) => {
                            renderer.load_gcode_segments(&verts, &ends);
                        }
                        WorkerCmd::SetPlateSize(pw, pd) => {
                            renderer.set_plate_size(pw, pd);
                        }
                    }
                }

                // Skip redundant GPU render passes if nothing actually changed.
                let render_key = (
                    yaw.to_bits(),
                    pitch.to_bits(),
                    zoom.to_bits(),
                    w,
                    h,
                    mode as u32,
                    max_layer as u32,
                    ms.to_bits(),
                    mr.to_bits(),
                );
                if !had_cmds && last_rendered_key == Some(render_key) {
                    continue;
                }
                last_rendered_key = Some(render_key);

                renderer.set_base_color(bc[0], bc[1], bc[2], bc[3]);
                renderer.set_clear_color(cc[0], cc[1], cc[2], cc[3]);
                renderer.set_mesh_transform(ms, mr);
                renderer.set_camera(yaw, pitch, zoom, w, h);
                renderer.set_view_mode(mode, max_layer);

                if renderer.render_rgba_into(&mut worker_buf).is_ok() {
                    let (lock, _) = &*bg;
                    if let Ok(mut st) = lock.lock() {
                        std::mem::swap(&mut st.frame_rgba, &mut worker_buf);
                        st.frame_w = renderer.width;
                        st.frame_h = renderer.height;
                        st.frame_id = st.frame_id.wrapping_add(1).max(1);
                    }
                }
                // If no new frame is queued immediately, flush the pending readback slot
                // so the exact latest frame (post-slice, post-mode-switch, or idle) lands.
                let queue_empty = {
                    let (lock, _) = &*bg;
                    lock.lock().map(|st| !st.dirty && st.cmds.is_empty()).unwrap_or(true)
                };
                if queue_empty {
                    if let Ok(true) = renderer.flush_pending_readback(&mut worker_buf) {
                        let (lock, _) = &*bg;
                        if let Ok(mut st) = lock.lock() {
                            std::mem::swap(&mut st.frame_rgba, &mut worker_buf);
                            st.frame_w = renderer.width;
                            st.frame_h = renderer.height;
                            st.frame_id = st.frame_id.wrapping_add(1).max(1);
                        }
                    }
                }
            }
        });

        Self {
            shared,
            thread: Some(handle),
            last_polled_id: 0,
        }
    }
}

impl Drop for AsyncWgpuRenderer {
    fn drop(&mut self) {
        {
            let (lock, cv) = &*self.shared;
            if let Ok(mut st) = lock.lock() {
                st.shutdown = true;
                cv.notify_all();
            }
        }
        if let Some(t) = self.thread.take() {
            let _ = t.join();
        }
    }
}

#[no_mangle]
pub extern "C" fn rf_async_new(width: u32, height: u32) -> *mut c_void {
    Box::into_raw(Box::new(AsyncWgpuRenderer::new(width, height))) as *mut c_void
}

#[no_mangle]
pub unsafe extern "C" fn rf_async_free(ptr: *mut c_void) {
    if !ptr.is_null() {
        drop(Box::from_raw(ptr as *mut AsyncWgpuRenderer));
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_async_set_camera(
    ptr: *mut c_void,
    yaw: f32,
    pitch: f32,
    zoom: f32,
    width: u32,
    height: u32,
) {
    if let Some(a) = (ptr as *mut AsyncWgpuRenderer).as_ref() {
        let (lock, cv) = &*a.shared;
        if let Ok(mut st) = lock.lock() {
            st.yaw = yaw;
            st.pitch = pitch;
            st.zoom = zoom;
            st.width = width.max(1);
            st.height = height.max(1);
            st.dirty = true;
            cv.notify_one();
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_async_set_mode(
    ptr: *mut c_void,
    mode: u32,
    max_layer: u32,
) {
    if let Some(a) = (ptr as *mut AsyncWgpuRenderer).as_ref() {
        let (lock, cv) = &*a.shared;
        if let Ok(mut st) = lock.lock() {
            st.mode = match mode {
                1 => ViewMode::EditWireframe,
                2 => ViewMode::PreviewGcode,
                _ => ViewMode::EditSolid,
            };
            st.max_layer = max_layer as usize;
            st.dirty = true;
            cv.notify_one();
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_async_set_colors(
    ptr: *mut c_void,
    br: f32,
    bg: f32,
    bb: f32,
    ba: f32,
    cr: f32,
    cg: f32,
    cb: f32,
    ca: f32,
) {
    if let Some(a) = (ptr as *mut AsyncWgpuRenderer).as_ref() {
        let (lock, cv) = &*a.shared;
        if let Ok(mut st) = lock.lock() {
            st.base_color = [br, bg, bb, ba];
            st.clear_color = [cr as f64, cg as f64, cb as f64, ca as f64];
            st.dirty = true;
            cv.notify_one();
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_async_set_xform(
    ptr: *mut c_void,
    scale: f32,
    rot_z_deg: f32,
) {
    if let Some(a) = (ptr as *mut AsyncWgpuRenderer).as_ref() {
        let (lock, cv) = &*a.shared;
        if let Ok(mut st) = lock.lock() {
            st.mesh_scale = scale;
            st.mesh_rot_z_deg = rot_z_deg;
            st.dirty = true;
            cv.notify_one();
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_async_load_stl(
    ptr: *mut c_void,
    data: *const u8,
    len: usize,
) -> i32 {
    if ptr.is_null() || data.is_null() || len == 0 {
        return -1;
    }
    let a = &*(ptr as *mut AsyncWgpuRenderer);
    let owned = std::slice::from_raw_parts(data, len).to_vec();
    let (lock, cv) = &*a.shared;
    if let Ok(mut st) = lock.lock() {
        st.cmds.push(WorkerCmd::LoadStl(owned));
        st.dirty = true;
        cv.notify_one();
        0
    } else {
        -2
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_async_load_gcode(
    ptr: *mut c_void,
    verts: *const f32,
    vertex_count: usize,
    layer_ends: *const u32,
    layer_count: usize,
) -> i32 {
    if ptr.is_null() {
        return -1;
    }
    let a = &*(ptr as *mut AsyncWgpuRenderer);
    let (packed, ends) = if verts.is_null() || vertex_count == 0 || layer_ends.is_null() || layer_count == 0 {
        (Vec::new(), Vec::new())
    } else {
        let raw = std::slice::from_raw_parts(verts, vertex_count * 7);
        let ends = std::slice::from_raw_parts(layer_ends, layer_count).to_vec();
        let mut packed = Vec::with_capacity(vertex_count);
        for i in 0..vertex_count {
            let j = i * 7;
            packed.push(LineVertex {
                pos: [raw[j], raw[j + 1], raw[j + 2]],
                color: [raw[j + 3], raw[j + 4], raw[j + 5], raw[j + 6]],
            });
        }
        (packed, ends)
    };
    let (lock, cv) = &*a.shared;
    if let Ok(mut st) = lock.lock() {
        st.cmds.push(WorkerCmd::LoadGcode(packed, ends));
        st.dirty = true;
        cv.notify_one();
        0
    } else {
        -2
    }
}

#[no_mangle]
pub unsafe extern "C" fn rf_async_set_plate_size(
    ptr: *mut c_void,
    plate_w: f32,
    plate_d: f32,
) {
    if let Some(a) = (ptr as *mut AsyncWgpuRenderer).as_ref() {
        let (lock, cv) = &*a.shared;
        if let Ok(mut st) = lock.lock() {
            st.cmds.push(WorkerCmd::SetPlateSize(plate_w, plate_d));
            st.dirty = true;
            cv.notify_one();
        }
    }
}

/// Non-blocking poll: returns new frame_id (> 0) and copies RGBA bytes if a newer
/// frame is ready, 0 if no new frame is ready yet, or -1 if buffer is too small.
#[no_mangle]
pub unsafe extern "C" fn rf_async_poll_frame(
    ptr: *mut c_void,
    out_w: *mut u32,
    out_h: *mut u32,
    out_rgba: *mut u8,
    out_cap: usize,
) -> i64 {
    if ptr.is_null() || out_w.is_null() || out_h.is_null() || out_rgba.is_null() {
        return -2;
    }
    let a = &mut *(ptr as *mut AsyncWgpuRenderer);
    let (lock, _) = &*a.shared;
    let st = match lock.try_lock() {
        Ok(guard) => guard,
        Err(_) => return 0,
    };
    if st.frame_id == 0 || st.frame_id == a.last_polled_id || st.frame_rgba.is_empty() {
        return 0;
    }
    let needed = st.frame_rgba.len();
    if out_cap < needed {
        *out_w = st.frame_w;
        *out_h = st.frame_h;
        return -1;
    }
    *out_w = st.frame_w;
    *out_h = st.frame_h;
    std::ptr::copy_nonoverlapping(st.frame_rgba.as_ptr(), out_rgba, needed);
    a.last_polled_id = st.frame_id;
    st.frame_id as i64
}
