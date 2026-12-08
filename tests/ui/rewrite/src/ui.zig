const std = @import("std");
const ash = @import("ashbloom");

const vk = ash.vk;

const pipeline = ash.rendering.pipeline;
const linalg = ash.math.linalg;

const Vec = ash.math.linalg.Vec;

const VkInterface = ash.rendering.VkInterface;
const VulkanAllocator = ash.utils.VulkanAllocator;

const CommandBuffer = ash.rendering.CommandBuffer;
const Pipeline = ash.rendering.Pipeline;
const PipelineDescriptorSet = ash.rendering.PipelineDescriptorSet;
const RenderPass = ash.rendering.RenderPass;
const Swapchain = ash.rendering.Swapchain;

/// Represents an axis-aligned boundary.
pub const Bounds = struct
{
    position: Vec(f32, 2),
    scale: Vec(f32, 2)
};

/// Represents an axis-aligned boundary, most often an Element boundary, which is influenced by a boundary "above" or "parenting" it.
pub const Placement = struct
{
    /// Position of the element or boundary, relative to its parent. A value of 0 corresponds to either the left or bottom, a value of 1 corresponds to the right or top.
    position: Vec(f32, 2) = .init(.{0, 0}),
    /// Position offset in pixels.
    offset: Vec(f32, 2) = .init(.{0, 0}),
    /// Scale of the element or boundary, relative to its parent.
    scale: Vec(f32, 2) = .init(.{0, 0}),
    /// Size offset in pixels. Positive values increment the size in pixels, negative ones decrement the size.
    extension: Vec(f32, 2) = .init(.{0, 0}),
    /// Placement alignment. Determines the part of the boundary fixed to the point determined by the other 4 fields.
    alignment: Alignment = .{ .x = .Left, .y = .Bottom },

    pub const Alignment = struct
    {
        x: Horizontal,
        y: Vertical,

        pub const Horizontal = enum
        {
            Left,
            Center,
            Right
        };

        pub const Vertical = enum
        {
            Bottom,
            Center,
            Top
        };
    };

    pub fn get_bounds_from_parent(self: Placement, parent_bounds: Bounds) Bounds
    {
        ash.print_stdout("PARENT BOUNDS: ({d}, {d}), ({d}, {d})\n", .{parent_bounds.position.data[0], parent_bounds.position.data[1], parent_bounds.scale.data[0], parent_bounds.scale.data[1]});
        const scl_x = self.scale.data[0] * parent_bounds.scale.data[0] + self.extension.data[0];
        const scl_y = self.scale.data[1] * parent_bounds.scale.data[1] + self.extension.data[1];

        var pos_x = self.position.data[0] * parent_bounds.scale.data[0] + parent_bounds.position.data[0] + self.offset.data[0];
        var pos_y = self.position.data[1] * parent_bounds.scale.data[1] + parent_bounds.position.data[1] + self.offset.data[1];

        if(self.alignment.x == .Center)
        {
            pos_x -= scl_x / 2;
        }
        else if(self.alignment.x == .Right)
        {
            pos_x -= scl_x;
        }

        if(self.alignment.y == .Center)
        {
            pos_y -= scl_y / 2;
        }
        else if(self.alignment.y == .Top)
        {
            pos_y -= scl_y;
        }

        return .{
            .position = .init(.{pos_x, pos_y}),
            .scale = .init(.{scl_x, scl_y})
        };
    }
};

/// An interface representing the unit element of Ashbloom's UI system.
/// An axis-aligned box drawn onto the screen, which can have many appearances depending on the shaders (theme) used.
pub const Element = struct
{
    /// Context of this interface. Only time this should be `null` is for the container's `root` element.
    context: ?*anyopaque,
    /// Full boundaries of this element.
    bounds: Bounds,

    /// Parent of this element. Should only be `null` if this is a container's `root` element, or if this element hasn't been added to a container yet.
    parent: ?*Element,
    /// Children of this element.
    children: std.ArrayList(*Element),
    /// Location in this element's container's draw (vertex) buffer where this element's data is located. Should never be set manually.
    /// Used for element refreshes.
    data_location: ?usize,

    /// Collection of function pointers.
    vtable: VTable,

    pub const VTable = struct
    {
        fn_deinit: ?*const fn(*anyopaque, *const std.mem.Allocator) void = null,
        fn_get_placement: *const fn(*anyopaque) Placement,
        fn_get_vb_data: *const fn(*anyopaque, *Element, *const std.mem.Allocator) anyerror!?[]u8
    };

    /// Adds an element to this element, making it one of this element's children.
    pub fn add(self: *Element, allocator: *const std.mem.Allocator, element: *Element) !void
    {
        element.parent = self;
        try self.children.append(allocator.*, element);
    }

    /// Returns the vertex buffer data produced by this element.
    pub fn get_vb_data(self: *Element, allocator: *const std.mem.Allocator) !?[]u8
    {
        return self.vtable.fn_get_vb_data(self.context.?, self, allocator);
    }

    /// Removes a child element (by index) from this element, and deletes it.
    pub fn remove(self: *Element, allocator: *const std.mem.Allocator, index: usize) void
    {
        const e = self.children.orderedRemove(index);

        while(e.children.items.len > 0)
        {
            e.remove(allocator, 0);
        }

        e.children.deinit(allocator.*);

        if(e.vtable.fn_deinit != null) e.vtable.fn_deinit.?(e.context.?, allocator);
        allocator.destroy(e);
    }

    pub fn update_children_bounds(self: *Element) void
    {
        for(self.children.items) |c|
        {
            const placement = c.vtable.fn_get_placement(c.context.?);
            c.bounds = placement.get_bounds_from_parent(self.bounds);

            c.update_children_bounds();
        }
    }
};

pub const Container = struct
{
    /// Vulkan interface.
    vk_interface: *VkInterface,
    /// Vulkan allocator.
    vk_allocator: *VulkanAllocator,

    /// Root node of the element tree.
    root: Element,

    draw_buffer: ?VulkanAllocator.VulkanBufferAllocation,
    draw_count: usize,
    draw_resources: ?DrawResources,

    pub const DrawResources = struct
    {
        pipeline: *Pipeline,
        descriptor_set: *PipelineDescriptorSet,
        render_pass: *RenderPass,
        render_queue: vk.Queue,
        fn_update_uniforms: *const fn(Container, u16) anyerror!void,
        render_pass_is_reference: bool,

        pub fn deinit(self: *DrawResources, vk_interface: VkInterface) void
        {
            self.pipeline.deinit();
            vk_interface.allocator.destroy(self.pipeline);

            self.descriptor_set.deinit();
            vk_interface.allocator.destroy(self.descriptor_set);

            if(!self.render_pass_is_reference)
            {
                self.render_pass.deinit();
                vk_interface.allocator.destroy(self.render_pass);
            }
        }
    };

    fn get_element_tree_data(self: *Container, data: *std.ArrayList(u8), element: *Element) !void
    {
        if(element != &self.root)
        {
            const e_data = try element.get_vb_data(self.vk_interface.allocator);

            if(e_data != null)
            {
                element.data_location = data.items.len;
                try data.appendSlice(self.vk_interface.allocator.*, e_data.?);
                self.draw_count += 1;
                self.vk_interface.allocator.free(e_data.?);
            }
            else
            {
                element.data_location = null;
            }
        }

        for(element.children.items) |e|
        {
            try self.get_element_tree_data(data, e);
        }
    }

    /// This function should never be called.
    fn root_get_placement(_: *anyopaque) Placement
    {
        return undefined;
    }

    fn root_get_vb_data(_: *anyopaque, _: *Element, _: *const std.mem.Allocator) !?[]u8
    {
        return null;
    }

    pub fn add(self: *Container, element: *Element) !void
    {
        try self.root.add(self.vk_interface.allocator, element);
    }

    pub fn build(self: *Container) !void
    {
        if(self.draw_buffer != null)
        {
            try self.vk_interface.device.queueWaitIdle(self.draw_resources.?.render_queue);

            self.vk_allocator.free_buffer(self.draw_buffer.?);
            self.draw_buffer = null;
        }

        self.root.update_children_bounds();

        var data: std.ArrayList(u8) = try .initCapacity(self.vk_interface.allocator.*, 0);
        defer data.deinit(self.vk_interface.allocator.*);

        self.draw_count = 0;
        try self.get_element_tree_data(&data, &self.root);

        self.draw_buffer = if(data.items.len == 0) null else try self.vk_allocator.alloc_buffer(u8, data.items, .exclusive, .VertexBuffer);
    }

    pub fn deinit(self: *Container) void
    {
        while(self.root.children.items.len > 0)
        {
            self.remove(0);
        }

        self.root.children.deinit(self.vk_interface.allocator.*);

        if(self.draw_buffer != null)
        {
            self.vk_allocator.free_buffer(self.draw_buffer.?);
        }
    }

    pub fn draw(self: Container, command_buffer: *CommandBuffer, swapchain: *Swapchain, framebuffer: vk.Framebuffer) !void
    {
        // ash.print_stdout("Draw count: {d}\n", .{self.draw_count});
        // ash.print_stdout("Buffer size: {d}\n", .{self.draw_buffer.?.size});

        if(self.draw_resources == null) return;
        const dr = &self.draw_resources.?;

        try dr.fn_update_uniforms(self, @truncate(swapchain.current_image_index));

        try command_buffer.reset();

        const clear_value = vk.ClearValue {
            .color = .{ .float_32 = .{0, 0, 0, 0} }
        };

        try command_buffer.begin_recording();
        command_buffer.begin_render_pass(dr.render_pass, framebuffer, swapchain.extent, &.{clear_value});
        if(self.draw_buffer != null)
        {
            command_buffer.bind_pipeline(.graphics, dr.pipeline);
            command_buffer.bind_descriptor_set(.graphics, dr.pipeline, &dr.descriptor_set.sets[swapchain.current_image_index]);
            command_buffer.set_viewport_full(swapchain.extent);
            command_buffer.set_scissor(.{
                .offset = .{
                    .x = @intFromFloat(self.root.bounds.position.data[0]),
                    .y = @intFromFloat(self.root.bounds.position.data[1])
                },
                .extent = .{
                    .width = @intFromFloat(self.root.bounds.scale.data[0]),
                    .height = @intFromFloat(self.root.bounds.scale.data[1])
                }
            });
            command_buffer.bind_vertex_buffer(0, self.draw_buffer.?.buffer, @as(vk.DeviceSize, 0));
            command_buffer.draw(6, @truncate(self.draw_count));
        }
        command_buffer.end_render_pass();
        try command_buffer.end_recording();

        try swapchain.render(dr.render_queue);
    }

    pub fn init(vk_interface: *VkInterface, vk_allocator: *VulkanAllocator) !Container
    {
        return .{
            .vk_interface = vk_interface,
            .vk_allocator = vk_allocator,
            .root = .{
                .context = null,
                .bounds = .{
                    .position = .init(.{0, 0}),
                    .scale = .init(.{0, 0})
                },
                .parent = null,
                .children = try .initCapacity(vk_interface.allocator.*, 0),
                .data_location = null,
                .vtable = .{
                    .fn_deinit = null,
                    .fn_get_placement = root_get_placement,
                    .fn_get_vb_data = root_get_vb_data
                }
            },
            .draw_buffer = null,
            .draw_resources = null,
            .draw_count = 0
        };
    }

    pub fn remove(self: *Container, index: usize) void
    {
        self.root.remove(self.vk_interface.allocator, index);
    }

    pub fn set_bounds_and_build(self: *Container, bounds: Bounds) !void
    {
        self.root.bounds = bounds;
        try self.build();
    }
};

const ELEMENT_SIZE =
    4 * @sizeOf(f32) // pos
;

pub const Quad = struct
{
    enabled: bool,

    placement: Placement,
    color: Vec(f32, 4),

    pub const QuadElement = struct
    {
        enabled: bool,

        placement: Placement,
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

            const element_bounds = e.bounds;

            @memcpy(buffer[0..4], std.mem.asBytes(&element_bounds.position.data[0]));
            @memcpy(buffer[4..8], std.mem.asBytes(&element_bounds.position.data[1]));
            @memcpy(buffer[8..12], std.mem.asBytes(&element_bounds.scale.data[0]));
            @memcpy(buffer[12..16], std.mem.asBytes(&element_bounds.scale.data[1]));

            return buffer;
        }
    };

    pub fn new_element(self: Quad, allocator: *const std.mem.Allocator) !*Element
    {
        const context = try allocator.create(QuadElement);
        context.* = .{
            .enabled = self.enabled,
            .placement = self.placement,
            .color = self.color
        };

        const element = try allocator.create(Element);
        element.* = .{
            .context = context,
            .bounds = undefined,
            .parent = null,
            .children = try .initCapacity(allocator.*, 0),
            .data_location = null,
            .vtable = .{
                .fn_deinit = QuadElement.deinit,
                .fn_get_placement = QuadElement.get_placement,
                .fn_get_vb_data = QuadElement.get_vb_data
            }
        };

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

fn init_basic_pipeline_descriptor_set(vk_interface: *VkInterface, vk_allocator: *VulkanAllocator, swapchain: Swapchain, _: Container) !*PipelineDescriptorSet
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

    try ui_descriptor_set.build();

    return ui_descriptor_set;
}

fn init_basic_pipeline(vk_interface: *VkInterface, descriptor_set: PipelineDescriptorSet, render_pass: *RenderPass) !*Pipeline
{
    var ui_pipeline = try vk_interface.allocator.create(Pipeline);
    ui_pipeline.* = try .init(vk_interface);

    var pvi = try pipeline.PipelineVertexInput.init(vk_interface.allocator);
    defer pvi.deinit();

    try pvi.add_attribute(0, 0, vk.Format.r32g32b32a32_sfloat, 0);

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
    const width = container.root.bounds.scale.data[0];
    const height = container.root.bounds.scale.data[1];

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
