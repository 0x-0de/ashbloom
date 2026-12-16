const std = @import("std");
const ash = @import("ashbloom");

const glfw = ash.glfw;

const Vec = ash.math.linalg.Vec;

const ui = @import("ui.zig");

const Bounds = ui.Bounds;
const Container = ui.Container;
const Element = ui.Element;
const Placement = ui.Placement;

const basic = @import("basic.zig");

pub const ELEMENT_SIZE =
        @sizeOf(i32) + // draw mode
    4 * @sizeOf(f32) + // bounds
    4 * @sizeOf(f32) + // slice
    4 * @sizeOf(f32)   // coords
;

pub const Text = struct
{
    enabled: bool,
    font: *ash.ui.Font,
    text: std.ArrayList(u32),
    text_size: u32,

    pub const CharacterData = struct
    {
        x: f32,
        y: f32,
        size: f32,
        advance: f32,
        offset_x: f32,
        offset_y: f32
    };

    pub const TextElement = struct
    {
        enabled: bool,
        text: []u32,
        ch_data: []CharacterData,

        parent_size: Vec(f32, 2),

        selection_start: usize,
        selection_end: usize,

        press_toggle: bool,

        pub fn deinit(context: *anyopaque, allocator: *const std.mem.Allocator) void
        {
            const self: *TextElement = @ptrCast(@alignCast(context));

            allocator.free(self.text);
            allocator.free(self.ch_data);
            allocator.destroy(self);
        }

        pub fn get_placement(_: *anyopaque) Placement
        {
            return .{
                .scale = .init(.{1, 1})
            };
        }

        pub fn get_vb_data(context: *anyopaque, e: *Element, allocator: *const std.mem.Allocator) !?[]u8
        {
            const self: *TextElement = @ptrCast(@alignCast(context));
            if(!self.enabled) return null;

            self.set_highlight_colors(e);

            var buffer = try allocator.alloc(u8, ELEMENT_SIZE);

            const element_bounds = e.get_draw_bounds();

            var draw_mode: i32 = 0;
            @memcpy(buffer[0..4], std.mem.asBytes(&draw_mode));

            @memcpy(buffer[4..12], std.mem.asBytes(&element_bounds.bounds.position.data));
            @memcpy(buffer[12..20], std.mem.asBytes(&element_bounds.bounds.scale.data));

            @memcpy(buffer[20..28], std.mem.asBytes(&element_bounds.slice.position.data));
            @memcpy(buffer[28..36], std.mem.asBytes(&element_bounds.slice.scale.data));

            const color_invisible: Vec(f32, 4) = .init(.{0.5, 0, 0, 1});
            @memcpy(buffer[36..52], std.mem.asBytes(&color_invisible.data));

            return buffer;
        }

        fn reposition_glyphs(self: *TextElement, interface: *Element, scale: Vec(f32, 2)) void
        {
            var cur_x: f32 = 0;
            var cur_y: f32 = 0;

            var height: f32 = 0;

            for(0..interface.children.items.len) |i|
            {
                const ch = &self.ch_data[i];
                ch.x = cur_x + ch.offset_x;
                ch.y = cur_y - ch.offset_y;

                cur_x += ch.advance;
                const proj_x = if(i == interface.children.items.len - 1) cur_x else cur_x + self.ch_data[i + 1].advance;
                if(scale.data[0] != 0 and proj_x >= scale.data[0])
                {
                    cur_x = 0;
                    cur_y -= ch.size;
                    height += ch.size;
                }
            }

            for(0..interface.children.items.len) |i|
            {
                const ch = &self.ch_data[i];
                ch.y += height;

                const c: *basic.Quad.QuadElement = @ptrCast(@alignCast(interface.children.items[i].context.?));
                c.placement.offset = .init(.{ch.x, ch.y});
            }
        }

        fn set_highlight_colors(self: TextElement, interface: *Element) void
        {
            for(0..interface.children.items.len) |i|
            {
                const ch = interface.children.items[i];
                const e: *basic.Quad.QuadElement = @ptrCast(@alignCast(ch.context.?));

                const min_index = @min(self.selection_start, self.selection_end);
                const max_index = @max(self.selection_start, self.selection_end);

                if(i >= min_index and i < max_index)
                {
                    e.color = .init(.{1, 1, 1, 0.5});
                }
                else
                {
                    e.color = .init(.{1, 1, 1, 0});
                }
            }
        }

        pub fn tick(context: *anyopaque, input: Container.ElementInput) Container.ElementOutput
        {
            const self: *TextElement = @ptrCast(@alignCast(context));

            const parent_bounds = input.interface.parent.?.draw_bounds;
            const parent_scale = parent_bounds.bounds.scale;

            if(parent_scale.data[0] != self.parent_size.data[0] or parent_scale.data[1] != self.parent_size.data[1])
            {
                self.reposition_glyphs(input.interface, parent_scale);
                input.interface.set_refresh(true);

                self.parent_size = parent_scale;
            }

            const cursor = input.window.get_cursor_pos(true);

            const c_x: f32 = @floatFromInt(cursor.x);
            const c_y: f32 = @floatFromInt(cursor.y);

            const lmb = input.window.get_mouse_button(glfw.MouseButton1) == glfw.Press;

            const prev_selection_start = self.selection_start;
            const prev_selection_end = self.selection_end;

            if(lmb and !self.press_toggle)
            {
                self.selection_start = 0;
                self.selection_end = 0;
            }

            if(lmb)
            {
                var located_index: ?usize = null;

                for(0..input.interface.children.items.len) |i|
                {
                    const ce = input.interface.children.items[i];

                    if(ce.point_is_within_element(.init(.{c_x, c_y})))
                    {
                        located_index = i;
                        break;
                    }
                }

                if(located_index == null)
                {
                    if(!self.press_toggle)
                    {
                        self.selection_start = 0;
                        self.selection_end = 0;
                    }
                }
                else
                {
                    if(!self.press_toggle)
                    {
                        self.selection_start = located_index.?;
                    }
                    else
                    {
                        self.selection_end = located_index.?;
                    }
                }
            }

            if(lmb and !self.press_toggle)
            {
                self.press_toggle = true;
            }
            else if(!lmb)
            {
                self.press_toggle = false;
            }

            if(lmb and (prev_selection_start != self.selection_start or prev_selection_end != self.selection_end))
            {
                input.interface.set_refresh(true);
            }

            return .{};
        }
    };

    pub fn new_element(self: Text, allocator: *const std.mem.Allocator) !*Element
    {
        const text = try allocator.alloc(u32, self.text.items.len);
        @memcpy(text, self.text.items);

        const ch_data = try allocator.alloc(CharacterData, text.len);

        var context = try allocator.create(TextElement);
        context.* = .{
            .enabled = self.enabled,
            .text = text,
            .ch_data = ch_data,
            .parent_size = .init(.{0, 0}),
            .selection_start = 0,
            .selection_end = 0,
            .press_toggle = false
        };

        var element = try allocator.create(Element);
        element.* = .{
            .context = context,
            .draw_bounds = undefined,
            .scroll_space = null,
            .parent = null,
            .children = try .initCapacity(allocator.*, 0),
            .data_location = null,
            .vtable = .{
                .fn_deinit = TextElement.deinit,
                .fn_get_placement = TextElement.get_placement,
                .fn_get_vb_data = TextElement.get_vb_data,
                .fn_tick = TextElement.tick
            }
        };

        for(text, 0..) |c, i|
        {
            const next_character = try self.font.request(c, self.text_size);
            const sa = next_character.suballocation;

            context.ch_data[i] = .{
                .x = undefined,
                .y = undefined,
                .size = @floatFromInt(self.text_size),
                .advance = @floatFromInt(next_character.advance),
                .offset_x = @floatFromInt(next_character.bearing_x),
                .offset_y = @as(f32, sa.scl_y * ui.Container.ATLAS_IMAGE_SIZE) - @as(f32, @floatFromInt(next_character.bearing_y))
            };

            const backing_quad: basic.Quad = .{
                .enabled = true,
                .color = .init(.{1, 1, 1, 0}),
                .placement = .{
                    .extension = .init(.{context.ch_data[i].advance, @floatFromInt(self.text_size)})
                }
            };

            const backing_quad_e = try backing_quad.new_element(allocator);

            const glyph: basic.Glyph = .{
                .enabled = true,
                .placement = .{
                    .extension = .init(.{sa.scl_x * ui.Container.ATLAS_IMAGE_SIZE, sa.scl_y * ui.Container.ATLAS_IMAGE_SIZE})
                },
                .coords = .init(.{sa.pos_x, sa.pos_y, sa.scl_x, sa.scl_y})
            };

            const glyph_e = try glyph.new_element(allocator);

            try backing_quad_e.add(allocator, glyph_e);
            try element.add(allocator, backing_quad_e);
        }

        return element;
    }

    pub fn str_to_unicode(allocator: *const std.mem.Allocator, str: []const u8) !std.ArrayList(u32)
    {
        var list: std.ArrayList(u32) = try .initCapacity(allocator.*, str.len);

        for(str) |s|
        {
            list.appendAssumeCapacity(s);
        }

        return list;
    }
};
