const std = @import("std");
const ash = @import("ashbloom");

const physics = @import("physics.zig");

const glfw = ash.glfw;
const vk = ash.vk;

const VkContext = ash.rendering.VkContext;
const VkInterface = ash.rendering.VkInterface;

const Vec = ash.math.linalg.Vec;

var allocator: std.mem.Allocator = undefined;

var window: ash.rendering.Window = undefined;

var debug_required_instance_extensions: [1][*:0]const u8 = .{
    vk.instance_extensions.ext_debug_utils.name
};

var debug_required_validation_layers: [1][*:0]const u8 = .{
    "VK_LAYER_KHRONOS_validation"
};

var required_device_extensions: [4][*:0]const u8 = .{
    vk.device_extensions.khr_swapchain.name,
    vk.device_extensions.khr_create_renderpass_2.name,
    vk.device_extensions.khr_depth_stencil_resolve.name,
    vk.device_extensions.khr_dynamic_rendering.name
};

var vk_context: VkContext = undefined;
var vk_interface: VkInterface = undefined;

var cmd_pool_graphics: vk.CommandPool = undefined;

var vk_allocator: ash.utils.VulkanAllocator = undefined;

const AppQueues = enum
{
    Graphics,
    Presentation
};

var vk_queues: std.EnumArray(AppQueues, vk.Queue) = .initUndefined();

fn deinit_vk_interface() void
{
    vk_allocator.deinit();

    vk_interface.device.destroyCommandPool(cmd_pool_graphics, null);

    vk_interface.deinit();
    vk_context.deinit();
}

fn init_vk_interface() !void
{
    const vk_context_opts: VkContext.InitOptions = .{
        .instance_extensions = &debug_required_instance_extensions,
        .instance_layers = &debug_required_validation_layers
    };

    vk_context = try .init(&allocator, vk_context_opts);

    var dynamic_rendering: vk.PhysicalDeviceDynamicRenderingFeaturesKHR = .{
        .dynamic_rendering = .true
    };

    const vk_interface_opts: VkInterface.InitOptions = .{
        .device_layers = &debug_required_validation_layers,
        .required_device_extensions = &required_device_extensions,
        .required_device_features = .{},
        .extensions = @ptrCast(&dynamic_rendering)
    };

    vk_interface = try .init(&vk_context, &window, vk_interface_opts);

    const queue_families = vk_interface.physical_device_queue_families.?;

    cmd_pool_graphics = try ash.rendering.commands.create_command_pool(&vk_interface, @truncate(queue_families.graphics_family_index.?));

    vk_queues.set(.Graphics, vk_interface.device.getDeviceQueue(@truncate(queue_families.graphics_family_index.?), 0));
    vk_queues.set(.Presentation, vk_interface.device.getDeviceQueue(@truncate(queue_families.present_family_index.?), 0));

    vk_allocator = try .init(&vk_interface, &allocator, .{
        .transfer_command_pool = &cmd_pool_graphics,
        .transfer_queue = vk_queues.getPtr(.Graphics),
        .page_size = 128 << 20,
        .staging_size = 32 << 20
    });
}

var swapchain: ash.rendering.Swapchain = undefined;

fn deinit_swapchain() void
{
    swapchain.deinit(true);
}

fn init_swapchain() !void
{
    swapchain = try .init(&window, &vk_interface, &vk_allocator, vk_interface.surfaces.items[0], cmd_pool_graphics, 1);
}

var ds_projection: ash.rendering.PipelineDescriptorSet = undefined;

var pipeline_vi: ash.rendering.PipelineVertexInput = undefined;
var pipeline: ash.rendering.Pipeline = undefined;

fn deinit_pipeline() void
{
    pipeline.deinit();
    ds_projection.deinit();
    pipeline_vi.deinit();
}

fn init_pipeline() !void
{
    pipeline_vi = try .init(&allocator);

    try pipeline_vi.add_attribute(0, 0, .r32g32_sfloat, 0);
    try pipeline_vi.add_attribute(0, 1, .r32_sfloat, 2 * @sizeOf(f32));
    try pipeline_vi.add_attribute(0, 2, .r32g32b32_sfloat, 3 * @sizeOf(f32));

    try pipeline_vi.build(0, .instance);

    ds_projection = try .init(&vk_interface, &vk_allocator, @truncate(swapchain.image_count));

    try ds_projection.add_binding(.{
        .binding_index = 0,
        .type = .uniform_buffer,
        .shader_stage = .{ .vertex = true },
        .info = .{ .buffer = .{
            .buffer_size = 16 * @sizeOf(f32)
        }}
    });

    try ds_projection.build();

    pipeline = try .init(&vk_interface);

    try pipeline.add_shader_module("../../res/shaders/balls_vert.spv", .{ .vertex = true });
    try pipeline.add_shader_module("../../res/shaders/balls_frag.spv", .{ .fragment = true });

    try pipeline.add_color_blend_attachment(ash.rendering.pipeline.color_blend_attachment_alpha_blend());

    try pipeline.add_descriptor_set(ds_projection);

    try pipeline.add_dynamic_state(.viewport);
    try pipeline.add_dynamic_state(.scissor);

    pipeline.set_vertex_input(&pipeline_vi);

    const attachment_format: vk.Format = swapchain.format.format;

    const info_pipeline_rendering: vk.PipelineRenderingCreateInfoKHR = .{
        .color_attachment_count = 1,
        .p_color_attachment_formats = @ptrCast(&attachment_format),
        .depth_attachment_format = .undefined,
        .stencil_attachment_format = .undefined,
        .view_mask = 0
    };

    try pipeline.build(.{ .Dynamic = info_pipeline_rendering });
}

fn update_descriptor_sets(set_index: u32) !void
{
    const fb = window.get_framebuffer_size();

    const f_width: f32 = @floatFromInt(fb.width);
    const f_height: f32 = @floatFromInt(fb.height);

    var projection = try ash.math.linalg.mat_projection_orthographic(&allocator, 0, f_width, 0, f_height, -1, 1);
    const projection_data = try ash.math.linalg.mat_slice_data(f32, projection);

    try ds_projection.place_data(@truncate(set_index), 0, f32, projection_data, 0);

    projection.deinit();
    allocator.free(projection_data);
}

fn get_ball_color(index: usize) Vec(f32, 3)
{
    const r = ash.gen.random.random_float(f32, u16, 2, .{19472, @truncate(index)}, 0, 1);
    const g = ash.gen.random.random_float(f32, u16, 2, .{55208, @truncate(index)}, 0, 1);
    const b = ash.gen.random.random_float(f32, u16, 2, .{10955, @truncate(index)}, 0, 1);

    return .init(.{r, g, b});
}

var simulation_should_run = true;
var simulation_toggle = false;

var simulation_step_toggle = false;

pub fn main() !void
{
    var dbg_alloc: std.heap.DebugAllocator(.{}) = .init;
    defer
    {
        const status = dbg_alloc.deinit();
        if(status != .ok)
        {
            @panic("Program terminating with memory leaks!");
        }
    }

    allocator = dbg_alloc.allocator();

    try ash.init(&allocator);
    defer ash.deinit();

    window = try .init(1280, 720, "Point masses");

    try init_vk_interface();
    defer deinit_vk_interface();

    try init_swapchain();
    defer deinit_swapchain();

    try init_pipeline();
    defer deinit_pipeline();

    var physics_system: physics.PhysicalSystem = try .init(&allocator, 60);
    defer physics_system.deinit();

    var mesh: ash.rendering.Mesh = try .init(&allocator, &vk_allocator, pipeline_vi, 0, 1);
    defer mesh.deinit();

    var physics_timer: f64 = glfw.getTime();

    var press_toggle = false;

    var prev_cursor_pos = window.get_cursor_pos(true);

    while(!window.should_close())
    {
        glfw.pollEvents();

        const swapchain_result = try swapchain.acquire_next_image();

        switch(swapchain_result)
        {
            .NoIssue => {},
            .Failure => { @panic("Failed to acquire swapchain image."); },
            .NewSwapchain => {}
        }

        var step_sim = false;
        if(window.get_key(glfw.KeyRight) == glfw.Press and !simulation_step_toggle)
        {
            step_sim = true;
            simulation_step_toggle = true;
        }
        else if(window.get_key(glfw.KeyRight) == glfw.Release)
        {
            simulation_step_toggle = false;
        }

        const physics_elapsed = glfw.getTime() - physics_timer;
        if(simulation_should_run or step_sim) physics_system.update(physics_elapsed);
        physics_timer = glfw.getTime();

        const fb = window.get_framebuffer_size();

        for(0..physics_system.bodies.items.len) |i|
        {
            if(physics_system.bodies.items[i].state.pos.data[0] < 0)
            {
                physics_system.bodies.items[i].state.pos.data[0] += @floatFromInt(fb.width);
            }
            else if(physics_system.bodies.items[i].state.pos.data[0] >= @as(f32, @floatFromInt(fb.width)))
            {
                physics_system.bodies.items[i].state.pos.data[0] -= @floatFromInt(fb.width);
            }

            if(physics_system.bodies.items[i].state.pos.data[1] < 0)
            {
                physics_system.bodies.items[i].state.pos.data[1] += @floatFromInt(fb.height);
            }
            else if(physics_system.bodies.items[i].state.pos.data[1] >= @as(f32, @floatFromInt(fb.height)))
            {
                physics_system.bodies.items[i].state.pos.data[1] -= @floatFromInt(fb.height);
            }
        }

        const cursor_pos = window.get_cursor_pos(true);
        const cursor_delta: vk.Offset2D = .{ .x = cursor_pos.x - prev_cursor_pos.x, .y = cursor_pos.y - prev_cursor_pos.y };
        prev_cursor_pos = cursor_pos;

        if(window.get_mouse_button(glfw.MouseButton1) == glfw.Press and !press_toggle)
        {
            press_toggle = true;
            
            try physics_system.add_body(.init(.{
                .pos = .init(.{@floatFromInt(cursor_pos.x), @floatFromInt(cursor_pos.y)}),
                .vel = .init(.{@floatFromInt(cursor_delta.x), @floatFromInt(cursor_delta.y)}),
                .mass = 1
            }));

            physics_system.bodies.items[physics_system.bodies.items.len - 1].state.vel.mul(50);
        }
        else if(window.get_mouse_button(glfw.MouseButton1) == glfw.Release)
        {
            press_toggle = false;
        }

        if(window.get_key(glfw.KeySpace) == glfw.Press and !simulation_toggle)
        {
            simulation_should_run = !simulation_should_run;
            simulation_toggle = true;
        }
        else if(window.get_key(glfw.KeySpace) == glfw.Release)
        {
            simulation_toggle = false;
        }

        try update_descriptor_sets(swapchain.current_image_index);

        // Raw rendering image barrier.

        const render_image_barrier: vk.ImageMemoryBarrier = .{
            .image = swapchain.images[swapchain.current_image_index],
            .old_layout = .undefined,
            .new_layout = .color_attachment_optimal,
            .src_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
            .dst_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
            .subresource_range = .{
                .aspect_mask = .{
                    .color = true
                },
                .base_array_layer = 0,
                .base_mip_level = 0,
                .layer_count = 1,
                .level_count = 1
            },
            .src_access_mask = .{
                .color_attachment_read = true
            },
            .dst_access_mask = .{
                .color_attachment_write = true
            }
        };

        const render_src_stage_mask: vk.PipelineStageFlags = .{
            .fragment_shader = true
        };

        const render_dst_stage_mask: vk.PipelineStageFlags = .{
            .color_attachment_output = true
        };

        _ = render_image_barrier;

        _ = render_src_stage_mask;
        _ = render_dst_stage_mask;

        const render_barrier: ash.rendering.commands.PipelineBarrier = .{
            .barrier = .{ .Image = .{
                .image = swapchain.images[swapchain.current_image_index],
                .old_layout = .undefined,
                .new_layout = .color_attachment_optimal,
                .subresource_range = .{
                    .aspect_mask = .{
                        .color = true
                    },
                    .base_array_layer = 0,
                    .base_mip_level = 0,
                    .layer_count = 1,
                    .level_count = 1
                },
                .accesses = .{
                    .src_access_mask = .{
                        .color_attachment_read = true
                    },
                    .dst_access_mask = .{
                        .color_attachment_write = true
                    }
                }
            }},
            .src_stage_mask = .{
                .fragment_shader = true
            },
            .dst_stage_mask = .{
                .color_attachment_output = true
            }
        };

        // Raw presentation image barrier.

        const present_image_barrier: vk.ImageMemoryBarrier = .{
            .image = swapchain.images[swapchain.current_image_index],
            .old_layout = .color_attachment_optimal,
            .new_layout = .present_src_khr,
            .src_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
            .dst_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
            .subresource_range = .{
                .aspect_mask = .{
                    .color = true
                },
                .base_array_layer = 0,
                .base_mip_level = 0,
                .layer_count = 1,
                .level_count = 1
            },
            .src_access_mask = .{
                .color_attachment_read = true
            },
            .dst_access_mask = .{
                .color_attachment_write = true
            }
        };

        const present_src_stage_mask: vk.PipelineStageFlags = .{
            .color_attachment_output = true
        };

        const present_dst_stage_mask: vk.PipelineStageFlags = .{
            .color_attachment_output = true
        };

        _ = present_image_barrier;

        _ = present_src_stage_mask;
        _ = present_dst_stage_mask;
        
        const present_barrier: ash.rendering.commands.PipelineBarrier = .{
            .barrier = .{ .Image = .{
                .image = swapchain.images[swapchain.current_image_index],
                .old_layout = .color_attachment_optimal,
                .new_layout = .present_src_khr,
                .subresource_range = .{
                    .aspect_mask = .{
                        .color = true
                    },
                    .base_array_layer = 0,
                    .base_mip_level = 0,
                    .layer_count = 1,
                    .level_count = 1
                },
                .accesses = .{
                    .src_access_mask = .{
                        .color_attachment_read = true
                    },
                    .dst_access_mask = .{
                        .color_attachment_write = true
                    }
                }
            }},
            .src_stage_mask = .{
                .color_attachment_output = true
            },
            .dst_stage_mask = .{
                .color_attachment_output = true
            }
        };

        const render_attachment: vk.RenderingAttachmentInfoKHR = .{
            .image_view = swapchain.image_views.items[swapchain.current_image_index],
            .clear_value = .{
                .color = .{
                    .float_32 = .{0.005, 0.01, 0.03, 1}
                }
            },
            .image_layout = .color_attachment_optimal,
            .load_op = .clear,
            .store_op = .store,
            .resolve_mode = .{},
            .resolve_image_layout = .undefined
        };

        const render_info: vk.RenderingInfoKHR = .{
            .color_attachment_count = 1,
            .layer_count = 1,
            .p_color_attachments = @ptrCast(&render_attachment),
            .view_mask = 0,
            .render_area = .{
                .offset = .{
                    .x = 0,
                    .y = 0
                },
                .extent = swapchain.extent
            }
        };

        try vk_interface.device.queueWaitIdle(vk_queues.get(.Graphics));

        if(mesh.vertices.items.len != physics_system.bodies.items.len)
        {
            mesh.vertices.clearAndFree(allocator);
            mesh.vertex_data.clearAndFree(allocator);

            const new_vertices = try mesh.add_vertices(physics_system.bodies.items.len);

            for(0..mesh.vertices.items.len) |i|
            {
                const color = get_ball_color(i);

                try new_vertices[i].add_attrib(physics_system.bodies.items[i].state.pos.data);
                try new_vertices[i].add_attrib(@as(f32, 25));
                try new_vertices[i].add_attrib(color.data);
            }

            try mesh.finalize_vertices();
            try mesh.build(false);
        }
        else
        {
            for(0..mesh.vertices.items.len) |i|
            {
                mesh.vertices.items[i].reset();
                const color = get_ball_color(i);

                try mesh.vertices.items[i].add_attrib(physics_system.bodies.items[i].state.pos.data);
                try mesh.vertices.items[i].add_attrib(@as(f32, 25));
                try mesh.vertices.items[i].add_attrib(color.data);
            }

            try mesh.build(false);
        }

        const command_buffer = try swapchain.get_next_command_buffer();

        try command_buffer.reset();
        try command_buffer.begin_recording();
        command_buffer.pipeline_barrier(render_barrier, .{});
        command_buffer.pipeline_barrier(present_barrier, .{});
        command_buffer.proxy.beginRenderingKHR(&render_info);
        command_buffer.bind_pipeline(.graphics, &pipeline);
        command_buffer.bind_descriptor_set(.graphics, &pipeline, &ds_projection.sets[swapchain.current_image_index]);
        command_buffer.set_viewport_scissor_full(swapchain.extent);
        if(mesh.num_vertices != 0)
        {
            try mesh.bind(command_buffer);
            mesh.draw_instances(command_buffer, 6);
        }
        command_buffer.proxy.endRenderingKHR();
        try command_buffer.end_recording();

        try swapchain.render(vk_queues.get(.Graphics));

        try swapchain.present(vk_queues.get(.Presentation));
    }
    
    try vk_interface.device.deviceWaitIdle();
}
