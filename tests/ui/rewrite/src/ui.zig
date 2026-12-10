const std = @import("std");
const ash = @import("ashbloom");

const vk = ash.vk;

const pipeline = ash.rendering.pipeline;
const linalg = ash.math.linalg;

const Vec = ash.math.linalg.Vec;

const VkInterface = ash.rendering.VkInterface;
const Window = ash.rendering.Window;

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

        ash.print_stdout("Final bounds: {d}, {d} : {d}, {d}\n", .{pos_x, pos_y, scl_x, scl_y});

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
        fn_get_vb_data: *const fn(*anyopaque, *Element, *const std.mem.Allocator) anyerror!?[]u8,
        fn_tick: ?*const fn(*anyopaque, Container.ElementInput) Container.ElementOutput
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

    pub fn tick(self: *Element, input: Container.ElementInput, poll: *Container.TickPoll) Container.ElementOutput
    {
        var output: Container.ElementOutput = .{
            .should_rebuild = false
        };

        self.tick_loop(input, &output, poll) catch 
        {
            @panic("[ASH|UI|ERR] Ran out of memory during element tick!");
        };

        return output;
    }

    fn tick_loop(self: *Element, input: Container.ElementInput, output: *Container.ElementOutput, poll: *Container.TickPoll) !void
    {
        var in = input;
        in.interface = self;

        if(self.vtable.fn_tick != null)
        {
            const next_output = self.vtable.fn_tick.?(self.context.?, in);
            if(next_output.should_rebuild)
            {
                output.should_rebuild = true;
            }
            else if(next_output.should_refresh)
            {
                try poll.elements_to_be_refreshed.append(input.allocator.*, self);
            }
        }

        for(0..self.children.items.len) |i|
        {
            try self.children.items[i].tick_loop(input, output, poll);
        }
    }

    /// Updates the `bounds` field of all children of this element, and all of it's children's children, and so on.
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

    window: *Window,

    tick_timer: f64,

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

    pub const ElementInput = struct
    {
        allocator: *const std.mem.Allocator,
        window: *Window,
        interface: *Element
    };

    pub const ElementOutput = struct
    {
        should_rebuild: bool = false,
        should_refresh: bool = false
    };

    pub const TickPoll = struct
    {
        elements_to_be_refreshed: std.ArrayList(*Element)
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

    pub fn init(vk_interface: *VkInterface, vk_allocator: *VulkanAllocator, window: *Window) !Container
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
                    .fn_get_vb_data = root_get_vb_data,
                    .fn_tick = null
                }
            },
            .draw_buffer = null,
            .draw_resources = null,
            .draw_count = 0,
            .window = window,
            .tick_timer = 0
        };
    }

    pub fn refresh_elements(self: *Container, elements: std.ArrayList(*Element)) !void
    {
        for(elements.items) |e|
        {
            if(e.data_location == null) continue;

            const element_data = try e.get_vb_data(self.vk_interface.allocator);
            try self.vk_allocator.overwrite_buffer(self.draw_buffer.?, u8, element_data.?, e.data_location.?);
            self.vk_interface.allocator.free(element_data.?);
        }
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

    pub fn update(self: *Container, timestep: f64) !void
    {
        self.tick_timer += timestep;

        const input: ElementInput = .{
            .allocator = self.vk_interface.allocator,
            .window = self.window,
            .interface = undefined
        };

        while(self.tick_timer > 1.0 / 60.0)
        {
            var poll: TickPoll = .{
                .elements_to_be_refreshed = try .initCapacity(self.vk_interface.allocator.*, 0)
            };

            const output = self.root.tick(input, &poll);
            self.tick_timer -= 1.0 / 60.0;

            try self.refresh_elements(poll.elements_to_be_refreshed);

            if(output.should_rebuild)
            {
                try self.build();
            }

            poll.elements_to_be_refreshed.deinit(self.vk_interface.allocator.*);
        }
    }
};

