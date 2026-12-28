const std = @import("std");
const ash = @import("ashbloom");

const glfw = ash.glfw;
const vk = ash.vk;

const ui = @import("ui.zig");
const basic = @import("basic.zig");
const basic_text = @import("basic_text.zig");

var debug_required_validation_layers: [1][*:0]const u8 = .{
    "VK_LAYER_KHRONOS_validation"
};

var debug_required_instance_extensions: [1][*:0]const u8 = .{
    vk.instance_extensions.ext_debug_utils.name
};

var required_device_extensions: [1][*:0]const u8 = .{
    vk.device_extensions.khr_swapchain.name
};

const Window = ash.rendering.Window;

var allocator: std.mem.Allocator = undefined;

var window: Window = undefined;

var vk_context: ash.rendering.VkContext = undefined;
var vk_interface: ash.rendering.VkInterface = undefined;
var vk_allocator: ash.utils.VulkanAllocator = undefined;

var vk_command_pool: vk.CommandPool = undefined;

const AppQueues = enum(u8)
{
    Graphics = 0,
    Presentation,
};

var vk_queues: std.EnumArray(AppQueues, vk.Queue) = .initUndefined();

/// Initializes the Vulkan context.
fn init_vk_interfaces() !void
{
    const vk_context_options: ash.rendering.VkContext.InitOptions = .{
        .instance_extensions = @ptrCast(&debug_required_instance_extensions),
        .instance_layers = @ptrCast(&debug_required_validation_layers),
    };

    const vk_interface_options: ash.rendering.VkInterface.InitOptions = .{
        .device_layers = @ptrCast(&debug_required_validation_layers),
        .required_device_extensions = @ptrCast(&required_device_extensions),
        .required_device_features = .{
            .logic_op = .true
        }

    };

    vk_context = try .init(&allocator, vk_context_options);
    vk_interface = try .init(&vk_context, &window, vk_interface_options);

    const queue_families = vk_interface.physical_device_queue_families.?;

    vk_queues.set(.Graphics, vk_interface.get_queue(@truncate(queue_families.graphics_family_index.?), 0));
    vk_queues.set(.Presentation, vk_interface.get_queue(@truncate(queue_families.present_family_index.?), 0));

    vk_command_pool = try ash.rendering.commands.create_command_pool(&vk_interface, @truncate(queue_families.graphics_family_index.?));

    vk_allocator = try .init(&vk_interface, &allocator, .{
        .transfer_command_pool = &vk_command_pool,
        .transfer_queue = vk_queues.getPtr(.Graphics),
        .page_size = 128 << 20, // 128 MB.
        .staging_size =  32 << 20 // 32 MB.
    });
}

/// Deinitializes the Vulkan context.
fn deinit_vk_interfaces() void
{
    vk_allocator.deinit();

    vk_interface.device.destroyCommandPool(vk_command_pool, null);
    vk_interface.deinit();

    vk_context.deinit();
}

/// The application's main and only UI container.
var app_ui_container: ui.Container = undefined;
/// The application's chosen text font.
var app_font: ash.ui.Font = undefined;

pub fn main() !void
{
    var dba: std.heap.DebugAllocator(.{}) = .{};
    defer {
        const dba_result = dba.deinit();
        if(dba_result == .leak)
        {
            std.debug.print("Program terminates with {d} memory leaks.\n", .{@intFromEnum(dba_result)});
        }
    }

    allocator = dba.allocator();

    try ash.init(&allocator);
    defer ash.deinit(&allocator);

    glfw.windowHint(glfw.ClientAPI, glfw.NoAPI);

    window = try .init(1280, 720, "UI rewrite test");
    defer window.destroy();

    try ash.rendering.window.add_window_to_input_manager(&allocator, &window);

    try init_vk_interfaces();
    defer deinit_vk_interfaces();

    var swapchain = try ash.rendering.Swapchain.init(&window, &vk_interface, &vk_allocator, vk_interface.surfaces.items[0], vk_command_pool, 1);
    defer swapchain.deinit(true);

    app_ui_container = try ui.Container.init(&vk_interface, &vk_allocator, &window);
    defer app_ui_container.deinit();

    var container_resources = try basic.init_container_draw_resources(&vk_interface, &vk_allocator, swapchain, app_ui_container, null, vk_queues.get(.Graphics));
    defer container_resources.deinit(vk_interface);
    app_ui_container.draw_resources = container_resources;

    const system_fonts = try ash.utils.misc.enumerate_system_fonts(&allocator);
    const selected_font_entry_1 = try ash.utils.misc.search_font_entries(system_fonts, &.{"Carlito-Regular", "arial"});
    const selected_font_entry_2 = try ash.utils.misc.search_font_entries(system_fonts, &.{"Carlito-Bold", "arial"});

    var font_1: ash.ui.Font = try .init(&vk_interface, &vk_allocator, selected_font_entry_1.path, &app_ui_container.atlas);
    defer font_1.deinit();

    var font_2: ash.ui.Font = try .init(&vk_interface, &vk_allocator, selected_font_entry_2.path, &app_ui_container.atlas);
    defer font_2.deinit();

    for(0..system_fonts.len) |i|
    {
        // ash.print_stdout("{s}\n", .{system_fonts[i].name});
        system_fonts[i].deinit(&allocator);
    }
    allocator.free(system_fonts);

    var framebuffers_ui = try swapchain.create_framebuffers(container_resources.render_pass, &.{});
    defer framebuffers_ui.deinit(allocator);
    defer swapchain.deinit_framebuffers(framebuffers_ui);

    var smile_tex: ash.utils.Texture2D = try .init(&vk_interface, &vk_allocator, "../../res/smile.bmp", .Subtexture);
    const smile_sa = try app_ui_container.add_texture(&smile_tex);
    smile_tex.deinit();

    var quad: basic.Quad = .{
        .enabled = true,
        .placement = .{
            .position = .init(.{0.5, 0.5}),
            .scale = .init(.{0.5, 0.5}),
            .alignment = .{
                .x = .Center,
                .y = .Center
            }
        },
        .scroll_space = .init(.{1000, 1000}),
        .color = .init(.{0.6, 0.6, 0.6, 1})
    };

    const quad_e = try quad.new_element(&allocator);

    for(0..10) |i| {
    for(0..10) |j|
    {
        const x: f32 = @as(f32, @floatFromInt(i)) / 10 + 0.05;
        const y: f32 = @as(f32, @floatFromInt(j)) / 10 + 0.05;

        if(i == 4 and j == 4)
        {
            const sub_quad: basic.Image = .{
                .enabled = true,
                .placement = .{
                    .position = .init(.{x, y}),
                    .scale = .init(.{0.09, 0.09}),
                    .alignment = .{
                        .x = .Center,
                        .y = .Center
                    }
                },
                .coords = .init(.{smile_sa.pos_x, smile_sa.pos_y, smile_sa.scl_x, smile_sa.scl_y})
            };

            const sub_quad_e = try sub_quad.new_element(&allocator);
            try quad_e.add(&allocator, sub_quad_e);
        }
        else
        {
            const sub_quad: basic.Quad = .{
                .enabled = true,
                .placement = .{
                    .position = .init(.{x, y}),
                    .scale = .init(.{0.09, 0.09}),
                    .alignment = .{
                        .x = .Center,
                        .y = .Center
                    }
                },
                .color = .init(.{x, y, 1, 1})
            };

            const sub_quad_e = try sub_quad.new_element(&allocator);
            try quad_e.add(&allocator, sub_quad_e);
        }
    }}

    const button: basic.Button = .{
        .enabled = true,
        .active = true,
        .placement = .{
            .position = .init(.{0, 0}),
            .offset = .init(.{0, 0}),
            .extension = .init(.{200, 100})
        },
        .color_idle = .init(.{0.5, 0.5, 1, 1}),
        .color_hover = .init(.{0.7, 0.7, 1, 1}),
        .color_press = .init(.{0.8, 0.8, 1, 1}),
        .color_inactive = .init(.{0.75, 0.75, 0.75, 1})
    };

    const button_e = try button.new_element(&allocator);

    const checkbox: basic.Checkbox = .{
        .enabled = true,
        .active = true,
        .placement = .{
            .position = .init(.{0, 0}),
            .offset = .init(.{10, 110}),
            .extension = .init(.{50, 50})
        },
        .color_border = .init(.{1, 1, 1, 1}),
        .color_hover = .init(.{1, 1, 1, 0.3}),
        .color_tick = .init(.{0, 1, 1, 1}),
        .color_inactive = .init(.{0.7, 0.7, 0.7, 1}),
        .border_width = 5,
        .ticked = false
    };

    const checkbox_e = try checkbox.new_element(&allocator);

    var slider: basic.Slider = .{
        .enabled = true,
        .active = true,
        .placement = .{
            .position = .init(.{0, 0}),
            .offset = .init(.{10, 170}),
            .extension = .init(.{100, 30})
        },
        .color_bar = .init(.{0.2, 0.2, 0.2, 1}),
        .color_knob_idle = .init(.{0.5, 0.5, 0.5, 1}),
        .color_knob_hover = .init(.{0.7, 0.7, 0.7, 1}),
        .color_knob_press = .init(.{0.8, 0.8, 0.8, 1}),
        .color_knob_inactive = .init(.{0.8, 0.8, 0.8, 1}),
        .bar_thickness = 5,
        .knob_thickness = 10,
        .steps = 0,
        .value = 0.5,
        .vertical = false
    };

    const slider_horizontal_e = try slider.new_element(&allocator);

    slider.placement.offset = .init(.{10, 210});
    slider.placement.extension = .init(.{30, 100});
    slider.steps = 5;
    slider.vertical = true;

    const slider_vertical_e = try slider.new_element(&allocator);

    const text_quad: basic.Quad = .{
        .enabled = true,
        .placement = .{
            .position = .init(.{0.5, 0}),
            .scale = .init(.{0.5, 0.2}),
        },
        .color = .init(.{0.2, 0.17, 0.15, 1})
    };

    const text_quad_e = try text_quad.new_element(&allocator);

    var unicode = try basic_text.Text.str_to_unicode(&allocator, "Well hello\nthere, this is a f1reallyf0 long string to test and see if this line wraps around or not.");
    try unicode.insert(allocator, 38, 1);
    try unicode.insert(allocator, 36, 1);
    try unicode.insert(allocator, 30, 1);
    try unicode.insert(allocator, 28, 1);
    const text: basic_text.Text = .{
        .enabled = true,
        .fonts = &.{&font_1, &font_2},
        .text = unicode,
        .default_text_size = 30
    };

    const text_e = try text.new_element(&allocator);
    unicode.deinit(allocator);

    try text_quad_e.add(&allocator, text_e);

    try app_ui_container.add(quad_e);
    try app_ui_container.add(button_e);
    try app_ui_container.add(checkbox_e);
    try app_ui_container.add(slider_horizontal_e);
    try app_ui_container.add(slider_vertical_e);
    try app_ui_container.add(text_quad_e);

    var cur_size = window.get_framebuffer_size();
    try app_ui_container.set_bounds_and_build(.{ .position = .init(.{0, 0}), .scale = .init(.{@floatFromInt(cur_size.width), @floatFromInt(cur_size.height)}) });

    var ui_timer = glfw.getTime();

    while(!window.should_close())
    {
        const prev_window_size: vk.Extent2D = .{
            .width = cur_size.width,
            .height = cur_size.height
        };

        glfw.pollEvents();

        const acquire_result = try swapchain.acquire_next_image();
        if(acquire_result == .NewSwapchain)
        {
            swapchain.deinit_framebuffers(framebuffers_ui);
            framebuffers_ui.deinit(allocator);
            framebuffers_ui = try swapchain.create_framebuffers(container_resources.render_pass, &.{});
        }

        cur_size = window.get_framebuffer_size();

        if(cur_size.width != prev_window_size.width or cur_size.height != prev_window_size.height)
        {
            try app_ui_container.set_bounds_and_build(.{ .position = .init(.{0, 0}), .scale = .init(.{@floatFromInt(cur_size.width), @floatFromInt(cur_size.height)})});
        }

        const ui_timer_elapsed = glfw.getTime() - ui_timer;
        try app_ui_container.update(ui_timer_elapsed);
        ui_timer = glfw.getTime();

        const command_buffer = try swapchain.get_next_command_buffer();
        try app_ui_container.draw(command_buffer, &swapchain, framebuffers_ui.items[swapchain.current_image_index]);

        try swapchain.present(vk_queues.get(.Presentation));
    }

    try vk_interface.device.deviceWaitIdle();
}
