const std = @import("std");
const ash = @import("ashbloom");

const window = ash.rendering.window;
const Window = window.Window;

const vk = ash.vk;
const glfw = ash.glfw;

const linalg = ash.math.linalg;
const pipeline = ash.rendering.pipeline;

const Vec = linalg.Vec;

const VkInterface = ash.rendering.VkInterface;
const VulkanAllocator = ash.utils.VulkanAllocator;

const CommandBuffer = ash.rendering.CommandBuffer;
const Pipeline = ash.rendering.Pipeline;
const PipelineDescriptorSet = ash.rendering.PipelineDescriptorSet;
const RenderPass = ash.rendering.RenderPass;
const Swapchain = ash.rendering.Swapchain;

const ContainerInputData = ash.ui.ContainerInputData;

const ui = @import("ui.zig");

const Bounds = ui.Bounds;
const Container = ui.Container;
const Element = ui.Element;
const Placement = ui.Placement;

pub const ELEMENT_SIZE =
        @sizeOf(i32) + // draw mode
    4 * @sizeOf(f32) + // bounds
    4 * @sizeOf(f32) + // slice
    4 * @sizeOf(f32)   // coords
;

pub fn default_scroll_input(element_input: Container.ElementInput, container_input: ContainerInputData, target_offset: *Vec(f32, 2)) void
{
    const cursor_x: f32 = @floatFromInt(container_input.cursor_pos.x);
    const cursor_y: f32 = @floatFromInt(container_input.cursor_pos.y);

    const slice_min_x = element_input.interface.draw_bounds.slice.position.data[0];
    const slice_min_y = element_input.interface.draw_bounds.slice.position.data[1];

    const slice_max_x = slice_min_x + element_input.interface.draw_bounds.slice.scale.data[0];
    const slice_max_y = slice_min_y + element_input.interface.draw_bounds.slice.scale.data[1];

    const cursor_within_slice = !(cursor_x < slice_min_x or cursor_x > slice_max_x or cursor_y < slice_min_y or cursor_y > slice_max_y);

    if(cursor_within_slice)
    {
        if(element_input.interface.scroll_space != null and container_input.scroll.x != 0)
        {
            const limit = element_input.interface.draw_bounds.bounds.scale.data[0] - element_input.interface.draw_bounds.slice.scale.data[0];
            target_offset.data[0] += @as(f32, @floatFromInt(container_input.scroll.x * 50));
            if(target_offset.data[0] < 0)
            {
                target_offset.data[0] = 0;
            }
            else if(target_offset.data[0] > limit)
            {
                target_offset.data[0] = limit;
            }
        }

        if(element_input.interface.scroll_space != null and container_input.scroll.y != 0)
        {
            const limit = element_input.interface.draw_bounds.bounds.scale.data[1] - element_input.interface.draw_bounds.slice.scale.data[1];
            target_offset.data[1] += @as(f32, @floatFromInt(container_input.scroll.y * 50));
            if(target_offset.data[1] < 0)
            {
                target_offset.data[1] = 0;
            }
            else if(target_offset.data[1] > limit)
            {
                target_offset.data[1] = limit;
            }
        }
    }

    const scroll_offset = &element_input.interface.scroll_space.?.position;

    if(scroll_offset.data[0] != target_offset.data[0] or scroll_offset.data[1] != target_offset.data[1])
    {
        const x_diff = target_offset.data[0] - scroll_offset.data[0];
        const y_diff = target_offset.data[1] - scroll_offset.data[1];

        scroll_offset.data[0] += x_diff / 3;
        scroll_offset.data[1] += y_diff / 3;

        element_input.interface.set_refresh(true);
    }
}

pub const Quad = struct
{
    enabled: bool,

    placement: Placement,
    scroll_space: Vec(f32, 2) = .init(.{0, 0}),

    color: Vec(f32, 4),

    pub const QuadElement = struct
    {
        enabled: bool,

        placement: Placement,
        scroll_space: Bounds,
        scroll_target_offset: Vec(f32, 2),

        color: Vec(f32, 4),

        pub fn deinit(context: *anyopaque, allocator: *const std.mem.Allocator) void
        {
            const self: *QuadElement = @ptrCast(@alignCast(context));
            allocator.destroy(self);
        }

        pub fn get_placement(context: *anyopaque) Placement
        {
            const self: *QuadElement = @ptrCast(@alignCast(context));
            return self.placement;
        }

        pub fn get_vb_data(context: *anyopaque, e: *Element, allocator: *const std.mem.Allocator) !?[]u8
        {
            const self: *QuadElement = @ptrCast(@alignCast(context));
            if(!self.enabled) return null;

            var buffer = try allocator.alloc(u8, ELEMENT_SIZE);

            const element_bounds = e.get_draw_bounds();

            var draw_mode: i32 = 0;
            @memcpy(buffer[0..4], std.mem.asBytes(&draw_mode));

            @memcpy(buffer[4..12], std.mem.asBytes(&element_bounds.bounds.position.data));
            @memcpy(buffer[12..20], std.mem.asBytes(&element_bounds.bounds.scale.data));

            @memcpy(buffer[20..28], std.mem.asBytes(&element_bounds.slice.position.data));
            @memcpy(buffer[28..36], std.mem.asBytes(&element_bounds.slice.scale.data));

            @memcpy(buffer[36..52], std.mem.asBytes(&self.color.data));

            return buffer;
        }

        pub fn tick(context: *anyopaque, input: Container.ElementInput) Container.ElementOutput
        {
            if(input.interface.scroll_space != null)
            {
                const self: *QuadElement = @ptrCast(@alignCast(context));

                const container_input = input.window.get_ui_container_input();
                default_scroll_input(input, container_input, &self.scroll_target_offset);
            }

            return .{};
        }
    };

    pub fn new_element(self: Quad, allocator: *const std.mem.Allocator) !*Element
    {
        const context = try allocator.create(QuadElement);
        context.* = .{
            .enabled = self.enabled,
            .placement = self.placement,
            .scroll_space = .{
                .position = .init(.{0, 0}),
                .scale = self.scroll_space
            },
            .scroll_target_offset = .init(.{0, 0}),
            .color = self.color
        };

        const element = try allocator.create(Element);
        element.* = .{
            .context = context,
            .draw_bounds = undefined,
            .scroll_space = if(self.scroll_space.data[0] == 0) null else context.scroll_space,
            .parent = null,
            .children = try .initCapacity(allocator.*, 0),
            .data_location = null,
            .vtable = .{
                .fn_deinit = QuadElement.deinit,
                .fn_get_placement = QuadElement.get_placement,
                .fn_get_vb_data = QuadElement.get_vb_data,
                .fn_tick = QuadElement.tick
            }
        };

        return element;
    }
};

pub const Image = struct
{
    enabled: bool,

    placement: Placement,
    scroll_space: Vec(f32, 2) = .init(.{0, 0}),

    coords: Vec(f32, 4),

    pub const ImageElement = struct
    {
        enabled: bool,

        placement: Placement,
        scroll_space: Bounds,
        scroll_target_offset: Vec(f32, 2),

        coords: Vec(f32, 4),

        pub fn deinit(context: *anyopaque, allocator: *const std.mem.Allocator) void
        {
            const self: *ImageElement = @ptrCast(@alignCast(context));
            allocator.destroy(self);
        }

        pub fn get_placement(context: *anyopaque) Placement
        {
            const self: *ImageElement = @ptrCast(@alignCast(context));
            return self.placement;
        }

        pub fn get_vb_data(context: *anyopaque, e: *Element, allocator: *const std.mem.Allocator) !?[]u8
        {
            const self: *ImageElement = @ptrCast(@alignCast(context));
            if(!self.enabled) return null;

            var buffer = try allocator.alloc(u8, ELEMENT_SIZE);

            const element_bounds = e.get_draw_bounds();

            var draw_mode: i32 = 1;
            @memcpy(buffer[0..4], std.mem.asBytes(&draw_mode));

            @memcpy(buffer[4..12], std.mem.asBytes(&element_bounds.bounds.position.data));
            @memcpy(buffer[12..20], std.mem.asBytes(&element_bounds.bounds.scale.data));

            @memcpy(buffer[20..28], std.mem.asBytes(&element_bounds.slice.position.data));
            @memcpy(buffer[28..36], std.mem.asBytes(&element_bounds.slice.scale.data));

            @memcpy(buffer[36..52], std.mem.asBytes(&self.coords.data));

            return buffer;
        }

        pub fn tick(context: *anyopaque, input: Container.ElementInput) Container.ElementOutput
        {
            if(input.interface.scroll_space != null)
            {
                const self: *ImageElement = @ptrCast(@alignCast(context));

                const container_input = input.window.get_ui_container_input();
                default_scroll_input(input, container_input, &self.scroll_target_offset);
            }

            return .{};
        }
    };

    pub fn new_element(self: Image, allocator: *const std.mem.Allocator) !*Element
    {
        const context = try allocator.create(ImageElement);
        context.* = .{
            .enabled = self.enabled,
            .placement = self.placement,
            .scroll_space = .{
                .position = .init(.{0, 0}),
                .scale = self.scroll_space
            },
            .scroll_target_offset = .init(.{0, 0}),
            .coords = self.coords
        };

        const element = try allocator.create(Element);
        element.* = .{
            .context = context,
            .draw_bounds = undefined,
            .scroll_space = if(self.scroll_space.data[0] == 0) null else context.scroll_space,
            .parent = null,
            .children = try .initCapacity(allocator.*, 0),
            .data_location = null,
            .vtable = .{
                .fn_deinit = ImageElement.deinit,
                .fn_get_placement = ImageElement.get_placement,
                .fn_get_vb_data = ImageElement.get_vb_data,
                .fn_tick = ImageElement.tick
            }
        };

        return element;
    }
};

pub const Glyph = struct
{
    enabled: bool,

    placement: Placement,
    coords: Vec(f32, 4),

    pub const GlyphElement = struct
    {
        enabled: bool,

        placement: Placement,
        coords: Vec(f32, 4),

        pub fn deinit(context: *anyopaque, allocator: *const std.mem.Allocator) void
        {
            const self: *GlyphElement = @ptrCast(@alignCast(context));
            allocator.destroy(self);
        }

        pub fn get_placement(context: *anyopaque) Placement
        {
            const self: *GlyphElement = @ptrCast(@alignCast(context));
            return self.placement;
        }

        pub fn get_vb_data(context: *anyopaque, e: *Element, allocator: *const std.mem.Allocator) !?[]u8
        {
            const self: *GlyphElement = @ptrCast(@alignCast(context));
            if(!self.enabled) return null;

            var buffer = try allocator.alloc(u8, ELEMENT_SIZE);

            const element_bounds = e.get_draw_bounds();

            var draw_mode: i32 = 2;
            @memcpy(buffer[0..4], std.mem.asBytes(&draw_mode));

            @memcpy(buffer[4..12], std.mem.asBytes(&element_bounds.bounds.position.data));
            @memcpy(buffer[12..20], std.mem.asBytes(&element_bounds.bounds.scale.data));

            @memcpy(buffer[20..28], std.mem.asBytes(&element_bounds.slice.position.data));
            @memcpy(buffer[28..36], std.mem.asBytes(&element_bounds.slice.scale.data));

            @memcpy(buffer[36..52], std.mem.asBytes(&self.coords.data));

            return buffer;
        }

        pub fn tick(_: *anyopaque, _: Container.ElementInput) Container.ElementOutput
        {
            return .{};
        }
    };

    pub fn new_element(self: Glyph, allocator: *const std.mem.Allocator) !*Element
    {
        const context = try allocator.create(GlyphElement);
        context.* = .{
            .enabled = self.enabled,
            .placement = self.placement,
            .coords = self.coords
        };

        const element = try allocator.create(Element);
        element.* = .{
            .context = context,
            .draw_bounds = undefined,
            .scroll_space = null,
            .parent = null,
            .children = try .initCapacity(allocator.*, 0),
            .data_location = null,
            .vtable = .{
                .fn_deinit = GlyphElement.deinit,
                .fn_get_placement = GlyphElement.get_placement,
                .fn_get_vb_data = GlyphElement.get_vb_data,
                .fn_tick = GlyphElement.tick
            }
        };

        return element;
    }
};

pub const Button = struct
{
    enabled: bool,
    active: bool,

    placement: Placement,

    color_idle: Vec(f32, 4),
    color_hover: Vec(f32, 4),
    color_press: Vec(f32, 4),
    color_inactive: Vec(f32, 4),

    pub const ButtonElement = struct
    {
        enabled: bool,
        active: bool,

        placement: Placement,

        color_idle: Vec(f32, 4),
        color_hover: Vec(f32, 4),
        color_press: Vec(f32, 4),
        color_inactive: Vec(f32, 4),

        target_mode: u8,

        pub fn deinit(context: *anyopaque, allocator: *const std.mem.Allocator) void
        {
            const self: *ButtonElement = @ptrCast(@alignCast(context));
            allocator.destroy(self);
        }

        pub fn get_placement(context: *anyopaque) Placement
        {
            const self: *ButtonElement = @ptrCast(@alignCast(context));
            return self.placement;
        }

        pub fn get_vb_data(context: *anyopaque, e: *Element, allocator: *const std.mem.Allocator) !?[]u8
        {
            const self: *ButtonElement = @ptrCast(@alignCast(context));
            if(!self.enabled) return null;

            var buffer = try allocator.alloc(u8, ELEMENT_SIZE);

            const element_bounds = e.get_draw_bounds();

            var draw_mode: i32 = 0;
            @memcpy(buffer[0..4], std.mem.asBytes(&draw_mode));

            @memcpy(buffer[4..12], std.mem.asBytes(&element_bounds.bounds.position.data));
            @memcpy(buffer[12..20], std.mem.asBytes(&element_bounds.bounds.scale.data));

            @memcpy(buffer[20..28], std.mem.asBytes(&element_bounds.slice.position.data));
            @memcpy(buffer[28..36], std.mem.asBytes(&element_bounds.slice.scale.data));

            var color = switch(self.target_mode)
            {
                0 => self.color_idle,
                1 => self.color_hover,
                2 => self.color_press,
                else => self.color_inactive
            };

            @memcpy(buffer[36..52], std.mem.asBytes(&color.data));

            return buffer;
        }

        pub fn tick(context: *anyopaque, input: Container.ElementInput) Container.ElementOutput
        {
            const self: *ButtonElement = @ptrCast(@alignCast(context));

            const cursor = input.window.get_cursor_pos(true);

            const c_x: f32 = @floatFromInt(cursor.x);
            const c_y: f32 = @floatFromInt(cursor.y);

            if(self.active)
            {
                if(input.interface.point_is_within_element(.init(.{c_x, c_y})))
                {
                    if(input.window.get_mouse_button(glfw.MouseButton1) == glfw.Press)
                    {
                        if(self.target_mode != 2) input.interface.set_refresh(false);
                        self.target_mode = 2;
                    }
                    else
                    {
                        if(self.target_mode != 1) input.interface.set_refresh(false);
                        self.target_mode = 1;
                    }
                }
                else
                {
                    if(self.target_mode != 0) input.interface.set_refresh(false);
                    self.target_mode = 0;
                }
            }
            else
            {
                if(self.target_mode != 3) input.interface.set_refresh(false);
                self.target_mode = 3;
            }

            return .{};
        }
    };

    pub fn new_element(self: Button, allocator: *const std.mem.Allocator) !*Element
    {
        const context = try allocator.create(ButtonElement);
        context.* = .{
            .enabled = self.enabled,
            .active = self.active,
            .placement = self.placement,
            .color_idle = self.color_idle,
            .color_hover = self.color_hover,
            .color_press = self.color_press,
            .color_inactive = self.color_inactive,
            .target_mode = 0
        };

        const element = try allocator.create(Element);
        element.* = .{
            .context = context,
            .draw_bounds = undefined,
            .scroll_space = null,
            .parent = null,
            .children = try .initCapacity(allocator.*, 0),
            .data_location = null,
            .vtable = .{
                .fn_deinit = ButtonElement.deinit,
                .fn_get_placement = ButtonElement.get_placement,
                .fn_get_vb_data = ButtonElement.get_vb_data,
                .fn_tick = ButtonElement.tick
            }
        };

        return element;
    }
};

pub const Checkbox = struct
{
    enabled: bool,
    active: bool,

    placement: Placement,

    color_border: Vec(f32, 4),
    color_hover: Vec(f32, 4),
    color_tick: Vec(f32, 4),
    color_inactive: Vec(f32, 4),

    border_width: f32,

    ticked: bool,

    pub const CheckboxElement = struct
    {
        enabled: bool,
        active: bool,

        placement: Placement,

        color_border: Vec(f32, 4),
        color_hover: Vec(f32, 4),
        color_tick: Vec(f32, 4),
        color_inactive: Vec(f32, 4),

        target_hover_state: bool,
        toggle_tick: bool,

        ticked: bool,

        pub fn deinit(context: *anyopaque, allocator: *const std.mem.Allocator) void
        {
            const self: *CheckboxElement = @ptrCast(@alignCast(context));
            allocator.destroy(self);
        }

        pub fn get_placement(context: *anyopaque) Placement
        {
            const self: *CheckboxElement = @ptrCast(@alignCast(context));
            return self.placement;
        }

        pub fn get_vb_data(context: *anyopaque, e: *Element, allocator: *const std.mem.Allocator) !?[]u8
        {
            const self: *CheckboxElement = @ptrCast(@alignCast(context));
            if(!self.enabled) return null;

            var buffer = try allocator.alloc(u8, ELEMENT_SIZE);

            const element_bounds = e.get_draw_bounds();

            var draw_mode: i32 = 0;
            @memcpy(buffer[0..4], std.mem.asBytes(&draw_mode));

            @memcpy(buffer[4..12], std.mem.asBytes(&element_bounds.bounds.position.data));
            @memcpy(buffer[12..20], std.mem.asBytes(&element_bounds.bounds.scale.data));

            @memcpy(buffer[20..28], std.mem.asBytes(&element_bounds.slice.position.data));
            @memcpy(buffer[28..36], std.mem.asBytes(&element_bounds.slice.scale.data));

            const color_invisible: Vec(f32, 4) = .init(.{0, 0, 0, 0});
            @memcpy(buffer[36..52], std.mem.asBytes(&color_invisible.data));

            return buffer;
        }

        pub fn tick(context: *anyopaque, input: Container.ElementInput) Container.ElementOutput
        {
            const self: *CheckboxElement = @ptrCast(@alignCast(context));
            const cursor = input.window.get_cursor_pos(true);

            const c_x: f32 = @floatFromInt(cursor.x);
            const c_y: f32 = @floatFromInt(cursor.y);

            if(self.active)
            {
                const hover_element = input.interface.children.items[0];
                const hover_quad: *Quad.QuadElement = @ptrCast(@alignCast(hover_element.context.?));

                if(input.interface.point_is_within_element(.init(.{c_x, c_y})))
                {
                    if(self.target_hover_state != true) hover_element.set_refresh(false);
                    self.target_hover_state = true;

                    hover_quad.color = self.color_hover;

                    if(!self.toggle_tick and input.window.get_mouse_button(glfw.MouseButton1) == glfw.Press)
                    {
                        const tick_element = input.interface.children.items[5];
                        tick_element.set_refresh(false);

                        const tick_quad: *Quad.QuadElement = @ptrCast(@alignCast(tick_element.context.?));

                        self.ticked = !self.ticked;
                        self.toggle_tick = true;

                        tick_quad.color = if(self.ticked) self.color_tick else .init(.{0, 0, 0, 0});
                    }
                }
                else
                {
                    if(self.target_hover_state != false) hover_element.set_refresh(false);
                    self.target_hover_state = false;

                    hover_quad.color = .init(.{0, 0, 0, 0});
                }

                if(input.window.get_mouse_button(glfw.MouseButton1) == glfw.Release)
                {
                    self.toggle_tick = false;
                }
            }
            else
            {
                
            }

            return .{};
        }
    };

    pub fn new_element(self: Checkbox, allocator: *const std.mem.Allocator) !*Element
    {
        const context = try allocator.create(CheckboxElement);
        context.* = .{
            .enabled = self.enabled,
            .active = self.active,
            .placement = self.placement,
            .color_border = self.color_border,
            .color_hover = self.color_hover,
            .color_tick = self.color_tick,
            .color_inactive = self.color_inactive,
            .target_hover_state = false,
            .toggle_tick = false,
            .ticked = self.ticked
        };

        var background: Quad = .{
            .enabled = true,
            .placement = .{
                .scale = .init(.{1, 1})
            },
            .color = .init(.{0, 0, 0, 0})
        };

        const background_e = try background.new_element(allocator);

        var border: Quad = .{
            .enabled = true,
            .placement = .{
                .scale = .init(.{0, 1}),
                .extension = .init(.{self.border_width, 0})
            },
            .color = self.color_border
        };

        const border_left = try border.new_element(allocator);

        border.placement.position = .init(.{1, 0});
        border.placement.alignment.x = .Right;

        const border_right = try border.new_element(allocator);

        border.placement = .{
            .position = .init(.{0, 0}),
            .scale = .init(.{1, 0}),
            .extension = .init(.{0, self.border_width}),
            .alignment = .{
                .x = .Left,
                .y = .Bottom
            }
        };

        const border_bottom = try border.new_element(allocator);

        border.placement.position = .init(.{0, 1});
        border.placement.alignment.y = .Top;

        const border_top = try border.new_element(allocator);

        var tick: Quad = .{
            .enabled = true,
            .placement = .{
                .position = .init(.{0.5, 0.5}),
                .scale = .init(.{1, 1}),
                .extension = .init(.{-self.border_width * 4, -self.border_width * 4}),
                .alignment = .{
                    .x = .Center,
                    .y = .Center
                }
            },
            .color = if(context.ticked) self.color_tick else .init(.{0, 0, 0, 0})
        };

        const tick_e = try tick.new_element(allocator);

        var element = try allocator.create(Element);
        element.* = .{
            .context = context,
            .draw_bounds = undefined,
            .scroll_space = null,
            .parent = null,
            .children = try .initCapacity(allocator.*, 0),
            .data_location = null,
            .vtable = .{
                .fn_deinit = CheckboxElement.deinit,
                .fn_get_placement = CheckboxElement.get_placement,
                .fn_get_vb_data = CheckboxElement.get_vb_data,
                .fn_tick = CheckboxElement.tick
            }
        };

        try element.add(allocator, background_e);

        try element.add(allocator, border_left);
        try element.add(allocator, border_right);
        try element.add(allocator, border_bottom);
        try element.add(allocator, border_top);

        try element.add(allocator, tick_e);

        return element;
    }
};

pub const Slider = struct
{
    enabled: bool,
    active: bool,

    placement: Placement,

    color_bar: Vec(f32, 4),
    color_knob_idle: Vec(f32, 4),
    color_knob_hover: Vec(f32, 4),
    color_knob_press: Vec(f32, 4),
    color_knob_inactive: Vec(f32, 4),

    steps: f32,
    value: f32,

    vertical: bool,

    bar_thickness: f32,
    knob_thickness: f32,

    pub const SliderElement = struct
    {
        enabled: bool,
        active: bool,

        placement: Placement,

        color_bar: Vec(f32, 4),
        color_knob_idle: Vec(f32, 4),
        color_knob_hover: Vec(f32, 4),
        color_knob_press: Vec(f32, 4),
        color_knob_inactive: Vec(f32, 4),

        steps: f32,
        value: f32,

        vertical: bool,

        target_knob_state: u8,
        is_pressing: bool,

        pub fn deinit(context: *anyopaque, allocator: *const std.mem.Allocator) void
        {
            const self: *SliderElement = @ptrCast(@alignCast(context));
            allocator.destroy(self);
        }

        pub fn get_placement(context: *anyopaque) Placement
        {
            const self: *SliderElement = @ptrCast(@alignCast(context));
            return self.placement;
        }

        pub fn get_vb_data(context: *anyopaque, e: *Element, allocator: *const std.mem.Allocator) !?[]u8
        {
            const self: *SliderElement = @ptrCast(@alignCast(context));
            if(!self.enabled) return null;

            var buffer = try allocator.alloc(u8, ELEMENT_SIZE);

            const element_bounds = e.get_draw_bounds();

            var draw_mode: i32 = 0;
            @memcpy(buffer[0..4], std.mem.asBytes(&draw_mode));

            @memcpy(buffer[4..12], std.mem.asBytes(&element_bounds.bounds.position.data));
            @memcpy(buffer[12..20], std.mem.asBytes(&element_bounds.bounds.scale.data));

            @memcpy(buffer[20..28], std.mem.asBytes(&element_bounds.slice.position.data));
            @memcpy(buffer[28..36], std.mem.asBytes(&element_bounds.slice.scale.data));

            const color_invisible: Vec(f32, 4) = .init(.{0, 0, 0, 0});
            @memcpy(buffer[36..52], std.mem.asBytes(&color_invisible.data));

            return buffer;
        }

        pub fn tick(context: *anyopaque, input: Container.ElementInput) Container.ElementOutput
        {
            const self: *SliderElement = @ptrCast(@alignCast(context));
            const cursor = input.window.get_cursor_pos(true);

            const c_x: f32 = @floatFromInt(cursor.x);
            const c_y: f32 = @floatFromInt(cursor.y);

            const bar_element = input.interface.children.items[0];

            const knob_element = input.interface.children.items[1];
            const knob_quad: *Quad.QuadElement = @ptrCast(@alignCast(knob_element.context.?));

            if(self.is_pressing)
            {
                const bounds = bar_element.draw_bounds.bounds;
                if(!self.vertical)
                {
                    var value = (c_x - bounds.position.data[0]) / bounds.scale.data[0];

                    if(self.steps != 0)
                    {
                        value *= (self.steps + 1);
                        value = @floor(value);
                        value /= self.steps;
                    }

                    if(knob_quad.placement.position.data[0] != value)
                    {
                        if(value < 0) value = 0;
                        if(value > 1) value = 1;
                        knob_quad.placement.position.data[0] = value;
                        knob_element.set_refresh(false);
                    }
                }
                else
                {
                    var value = (c_y - bounds.position.data[1]) / bounds.scale.data[1];

                    if(self.steps != 0)
                    {
                        value *= (self.steps + 1);
                        value = @floor(value);
                        value /= self.steps;
                    }

                    if(knob_quad.placement.position.data[1] != value)
                    {
                        if(value < 0) value = 0;
                        if(value > 1) value = 1;
                        knob_quad.placement.position.data[1] = value;
                        knob_element.set_refresh(false);
                    }
                }
            }

            if(self.active)
            {
                if(input.interface.point_is_within_element(.init(.{c_x, c_y})))
                {
                    if(input.window.get_mouse_button(glfw.MouseButton1) == glfw.Press)
                    {
                        if(!self.is_pressing)
                        {
                            knob_quad.color = self.color_knob_press;
                            knob_element.set_refresh(false);

                            self.is_pressing = true;
                        }
                    }
                    else
                    {
                        if(self.target_knob_state != 1 and !self.is_pressing)
                        {
                            knob_quad.color = self.color_knob_hover;
                            knob_element.set_refresh(false);

                            self.target_knob_state = 1;
                        }
                    }
                }
                else
                {
                    if(self.target_knob_state != 0 and !self.is_pressing)
                    {
                        knob_quad.color = self.color_knob_idle;
                        knob_element.set_refresh(false);

                        self.target_knob_state = 0;
                    }
                }

                if(input.window.get_mouse_button(glfw.MouseButton1) == glfw.Release)
                {
                    self.is_pressing = false;
                }
            }

            return .{};
        }
    };

    pub fn new_element(self: Slider, allocator: *const std.mem.Allocator) !*Element
    {
        const context = try allocator.create(SliderElement);
        context.* = .{
            .enabled = self.enabled,
            .active = self.active,
            .placement = self.placement,
            .color_bar = self.color_bar,
            .color_knob_idle = self.color_knob_idle,
            .color_knob_hover = self.color_knob_hover,
            .color_knob_press = self.color_knob_press,
            .color_knob_inactive = self.color_knob_inactive,
            .steps = self.steps,
            .value = self.value,
            .vertical = self.vertical,
            .target_knob_state = 0,
            .is_pressing = false
        };

        var bar_e: *Element = undefined;
        var knob_e: *Element = undefined;

        if(self.vertical)
        {
            const bar: Quad = .{
                .enabled = true,
                .placement = .{
                    .position = .init(.{0.5, 0.5}),
                    .scale = .init(.{0, 1}),
                    .extension = .init(.{self.bar_thickness, 0}),
                    .alignment = .{
                        .x = .Center,
                        .y = .Center
                    }
                },
                .color = self.color_bar
            };

            bar_e = try bar.new_element(allocator);

            const knob: Quad = .{
                .enabled = true,
                .placement = .{
                    .position = .init(.{0.5, 0.5}),
                    .scale = .init(.{1, 0}),
                    .extension = .init(.{0, self.knob_thickness}),
                    .alignment = .{
                        .x = .Center,
                        .y = .Center
                    }
                },
                .color = self.color_knob_idle
            };

            knob_e = try knob.new_element(allocator);
        }
        else
        {
            const bar: Quad = .{
                .enabled = true,
                .placement = .{
                    .position = .init(.{0.5, 0.5}),
                    .scale = .init(.{1, 0}),
                    .extension = .init(.{0, self.bar_thickness}),
                    .alignment = .{
                        .x = .Center,
                        .y = .Center
                    }
                },
                .color = self.color_bar
            };

            bar_e = try bar.new_element(allocator);

            const knob: Quad = .{
                .enabled = true,
                .placement = .{
                    .position = .init(.{0.5, 0.5}),
                    .scale = .init(.{0, 1}),
                    .extension = .init(.{self.knob_thickness, 0}),
                    .alignment = .{
                        .x = .Center,
                        .y = .Center
                    }
                },
                .color = self.color_knob_idle
            };

            knob_e = try knob.new_element(allocator);
        }

        var element = try allocator.create(Element);

        element.* = .{
            .context = context,
            .draw_bounds = undefined,
            .scroll_space = null,
            .parent = null,
            .children = try .initCapacity(allocator.*, 0),
            .data_location = null,
            .vtable = .{
                .fn_deinit = SliderElement.deinit,
                .fn_get_placement = SliderElement.get_placement,
                .fn_get_vb_data = SliderElement.get_vb_data,
                .fn_tick = SliderElement.tick
            }
        };

        try element.add(allocator, bar_e);
        try element.add(allocator, knob_e);

        return element;
    }
};

pub fn init_basic_render_pass(vk_interface: *VkInterface, swapchain: Swapchain) !*RenderPass
{
    const color_subpass: RenderPass.Subpass = .{
        .color_attachment_index = 0,
        .color_attachment_layout = .color_attachment_optimal,
        .subpass_bind_point = .graphics,
        .subpass_dependency = .{
            .src_subpass = vk.SUBPASS_EXTERNAL,
            .dst_subpass = undefined,
            .src_access_mask = .{},
            .src_stage_mask = .{
                .color_attachment_output = true
            },
            .dst_access_mask = .{
                .color_attachment_write = true
            },
            .dst_stage_mask = .{
                .color_attachment_output = true
            }
        }
    };

    var ui_render_pass = try vk_interface.allocator.create(RenderPass);
    ui_render_pass.* = try .init(vk_interface);

    try ui_render_pass.add_attachment_description_no_stencil_multisample(swapchain.format.format, .clear, .store, .undefined, .present_src_khr);
    try ui_render_pass.add_subpass(color_subpass);
    try ui_render_pass.build();

    return ui_render_pass;
}

fn init_basic_pipeline_descriptor_set(vk_interface: *VkInterface, vk_allocator: *VulkanAllocator, swapchain: Swapchain, container: Container) !*PipelineDescriptorSet
{
    var ui_descriptor_set = try vk_interface.allocator.create(PipelineDescriptorSet);
    ui_descriptor_set.* = try .init(vk_interface, vk_allocator, @truncate(swapchain.image_count));

    try ui_descriptor_set.add_binding(.{
        .binding_index = 0,
        .type = .uniform_buffer,
        .shader_stage = .{
            .vertex = true
        },
        .info = .{ .buffer = .{
            .buffer_size = 16 * @sizeOf(f32)
        }}
    });

    try ui_descriptor_set.add_binding(.{
        .binding_index = 1,
        .type = .combined_image_sampler,
        .shader_stage = .{
            .fragment = true
        },
        .info = .{ .image = .{
            .image_layout = .shader_read_only_optimal,
            .image_view = container.atlas.image_view,
            .image_sampler = container.atlas.sampler
        }}
    });

    try ui_descriptor_set.build();

    return ui_descriptor_set;
}

fn init_basic_pipeline(vk_interface: *VkInterface, descriptor_set: PipelineDescriptorSet, render_pass: *RenderPass) !*Pipeline
{
    var ui_pipeline = try vk_interface.allocator.create(Pipeline);
    ui_pipeline.* = try .init(vk_interface);

    var pvi = try pipeline.PipelineVertexInput.init(vk_interface.allocator);
    defer pvi.deinit();

    try pvi.add_attribute(0, 0, vk.Format.r32_sint, 0);
    try pvi.add_attribute(0, 1, vk.Format.r32g32b32a32_sfloat, 1 * @sizeOf(f32));
    try pvi.add_attribute(0, 2, vk.Format.r32g32b32a32_sfloat, 5 * @sizeOf(f32));
    try pvi.add_attribute(0, 3, vk.Format.r32g32b32a32_sfloat, 9 * @sizeOf(f32));

    try pvi.build(0, vk.VertexInputRate.instance);

    try ui_pipeline.add_shader_module("../../res/ui_vert.spv", .{.vertex = true});
    try ui_pipeline.add_shader_module("../../res/ui_frag.spv", .{.fragment = true});

    try ui_pipeline.add_dynamic_state(vk.DynamicState.viewport);
    try ui_pipeline.add_dynamic_state(vk.DynamicState.scissor);

    try ui_pipeline.add_descriptor_set(descriptor_set);

    try ui_pipeline.add_color_blend_attachment(pipeline.color_blend_attachment_alpha_blend());

    ui_pipeline.set_vertex_input(&pvi);

    try ui_pipeline.build(.{ .FixedRenderPass = render_pass });

    return ui_pipeline;
}

fn update_ui_basic_uniforms(container: Container, set_index: u16) !void
{
    const width = container.root.draw_bounds.bounds.scale.data[0];
    const height = container.root.draw_bounds.bounds.scale.data[1];

    var projection = try linalg.mat_projection_orthographic(container.vk_interface.allocator, 0, width, 0, height, -1, 1);

    const projection_data = try linalg.mat_slice_data(f32, projection);

    projection.deinit();

    try container.draw_resources.?.descriptor_set.place_data(set_index, 0, f32, projection_data, 0);

    container.vk_interface.allocator.free(projection_data);
}

/// Creates a Container.DrawResources struct compatible with the basic UI element factories provided in this module.
pub fn init_container_draw_resources(vk_interface: *VkInterface, vulkan_allocator: *VulkanAllocator, swapchain: Swapchain, container: Container, render_pass: ?*RenderPass, render_queue: vk.Queue) !Container.DrawResources
{
    const rp = render_pass orelse try init_basic_render_pass(vk_interface, swapchain);

    const ui_descriptor_set = try init_basic_pipeline_descriptor_set(vk_interface, vulkan_allocator, swapchain, container);
    const ui_pipeline = try init_basic_pipeline(vk_interface, ui_descriptor_set.*, rp);

    return .{
        .render_pass = rp,
        .descriptor_set = ui_descriptor_set,
        .pipeline = ui_pipeline,
        .render_queue = render_queue,
        .fn_update_uniforms = update_ui_basic_uniforms,
        .render_pass_is_reference = render_pass != null
    };
}
