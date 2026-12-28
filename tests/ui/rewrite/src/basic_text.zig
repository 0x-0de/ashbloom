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
    fonts: []const *ash.ui.Font,
    text: std.ArrayList(u32),
    default_text_size: u32,

    pub const CharacterData = struct
    {
        x: f32,
        y: f32,
        size: f32,
        advance: f32,
        offset_x: f32,
        offset_y: f32
    };

    pub const FeedData = struct
    {
        type: FeedDataType,
        index: usize,
        value: usize,

        pub const FeedDataType = enum
        {
            Font,
            Size
        };
    };

    pub const TextElement = struct
    {
        enabled: bool,
        fonts: []const *ash.ui.Font,
        text: []u32,

        ch_data: []CharacterData,
        feed_data: []FeedData,

        parent_size: Vec(f32, 2),

        selection_start: ?usize,
        selection_end: ?usize,

        should_move_characters: bool,
        press_toggle: bool,

        input_timer: f32,

        pub fn deinit(context: *anyopaque, allocator: *const std.mem.Allocator) void
        {
            const self: *TextElement = @ptrCast(@alignCast(context));

            allocator.free(self.text);
            allocator.free(self.ch_data);
            allocator.free(self.feed_data);
            allocator.destroy(self);
        }

        pub fn get_placement(_: *anyopaque) Placement
        {
            return .{
                .scale = .init(.{1, 1})
            };
        }

        fn get_font_at(self: *TextElement, index: usize) usize
        {
            var font: usize = 0;

            for(0..self.feed_data.len) |i|
            {
                if(self.feed_data[i].index > index) return font;
                if(self.feed_data[i].type == .Font) font = self.feed_data[i].value;
            }

            return font;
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

        fn get_size_at(self: *TextElement, index: usize) u32
        {
            var size: u32 = 0;

            for(0..self.feed_data.len) |i|
            {
                if(self.feed_data[i].index > index) return size;
                if(self.feed_data[i].type == .Size) size = @truncate(self.feed_data[i].value);
            }

            return size;
        }

        pub fn insert_characters(self: *TextElement, input: Container.ElementInput, index: usize, characters: []u32) !void
        {
            const text = try input.allocator.alloc(u32, self.text.len + characters.len);
            const ch_data = try input.allocator.alloc(CharacterData, self.ch_data.len + characters.len);

            @memcpy(text[0..index], self.text[0..index]);
            @memcpy(text[index..index + characters.len], characters);
            @memcpy(text[index + characters.len..], self.text[index..]);

            @memcpy(ch_data[0..index], self.ch_data[0..index]);
            @memcpy(ch_data[index + characters.len..], self.ch_data[index..]);

            for(self.feed_data) |*f|
            {
                if(f.index > index)
                {
                    f.index += characters.len;
                }
            }

            for(0..characters.len) |i|
            {
                const ch = if(characters[i] == '\n') ' ' else characters[i];

                const fi = self.get_font_at(index);
                const si = self.get_size_at(index);

                ash.print_stdout("{d}, {d}\n", .{fi, si});

                const next_character = try self.fonts[fi].request(ch, si);
                const sa = next_character.suballocation;

                ch_data[index + i] = .{
                    .x = undefined,
                    .y = undefined,
                    .size = @floatFromInt(si),
                    .advance = @floatFromInt(next_character.advance),
                    .offset_x = @floatFromInt(next_character.bearing_x),
                    .offset_y = @as(f32, sa.scl_y * ui.Container.ATLAS_IMAGE_SIZE) - @as(f32, @floatFromInt(next_character.bearing_y))
                };

                const backing_quad: basic.Quad = .{
                    .enabled = true,
                    .color = .init(.{1, 1, 1, 0}),
                    .placement = .{
                        .extension = .init(.{ch_data[index + i].advance, @floatFromInt(si)})
                    }
                };

                const backing_quad_e = try backing_quad.new_element(input.allocator);

                const glyph: basic.Glyph = .{
                    .enabled = true,
                    .placement = .{
                        .extension = .init(.{sa.scl_x * ui.Container.ATLAS_IMAGE_SIZE, sa.scl_y * ui.Container.ATLAS_IMAGE_SIZE})
                    },
                    .coords = .init(.{sa.pos_x, sa.pos_y, sa.scl_x, sa.scl_y})
                };

                const glyph_e = try glyph.new_element(input.allocator);

                try backing_quad_e.add(input.allocator, glyph_e);
                try input.interface.insert(input.allocator, index + i, backing_quad_e);
            }

            input.allocator.free(self.text);
            input.allocator.free(self.ch_data);

            self.text = text;
            self.ch_data = ch_data;
        }

        pub fn remove_characters(self: *TextElement, input: Container.ElementInput, start: usize, length: usize) !void
        {
            if(length == 0) return;

            const new_len = self.ch_data.len - length;

            const new_text = try input.allocator.alloc(u32, new_len);
            const new_ch_data = try input.allocator.alloc(CharacterData, new_len);

            @memcpy(new_text[0..start], self.text[0..start]);
            @memcpy(new_text[start..new_len], self.text[start + length..self.ch_data.len]);

            @memcpy(new_ch_data[0..start], self.ch_data[0..start]);
            @memcpy(new_ch_data[start..new_len], self.ch_data[start + length..self.ch_data.len]);

            input.allocator.free(self.text);
            input.allocator.free(self.ch_data);

            self.text = new_text;
            self.ch_data = new_ch_data;

            for(0..length) |_|
            {
                input.interface.remove(input.allocator, start);
            }
        }

        fn reposition_glyphs(self: *TextElement, interface: *Element, scale: Vec(f32, 2)) void
        {
            var cur_x: f32 = 0;
            var cur_y: f32 = 0;

            var height: f32 = 0;

            var line_start: usize = 0;
            var last_line_break: usize = 0;
            var encountered_space = false;

            var text_index: usize = 0;

            while(text_index < self.text.len) : (text_index += 1)
            {
                const i = text_index;

                const ch = &self.ch_data[i];
                ch.x = cur_x + ch.offset_x;
                ch.y = cur_y - ch.offset_y;

                cur_x += ch.advance;
                const proj_x = if(i == self.text.len - 1) cur_x else cur_x + self.ch_data[i + 1].advance;

                if(self.text[i] == ' ' or self.text[i] == '\n')
                {
                    last_line_break = i;
                    encountered_space = true;
                }
                else if(!encountered_space)
                {
                    last_line_break = i;
                }

                if(scale.data[0] != 0 and (proj_x >= scale.data[0] or self.text[i] == '\n'))
                {
                    cur_x = 0;
                    cur_y -= ch.size;
                    height += ch.size;

                    text_index = if(last_line_break == line_start) text_index else last_line_break;
                    line_start = text_index;
                }
            }

            for(0..self.text.len) |i|
            {
                const ch = &self.ch_data[i];
                ch.y += height;

                const c_q: *basic.Quad.QuadElement = @ptrCast(@alignCast(interface.children.items[i].context.?));
                const c_g: *basic.Glyph.GlyphElement = @ptrCast(@alignCast(interface.children.items[i].children.items[0].context.?));
                
                c_q.placement.offset = .init(.{ch.x - ch.offset_x, ch.y + ch.offset_y});
                c_g.placement.offset = .init(.{ch.offset_x, -ch.offset_y});
            }
        }

        fn set_highlight_colors(self: TextElement, interface: *Element) void
        {
            for(0..self.ch_data.len) |i|
            {
                const ch = interface.children.items[i];
                const e: *basic.Quad.QuadElement = @ptrCast(@alignCast(ch.context.?));

                if(self.selection_start != null and self.selection_end != null)
                {
                    const min_index = @min(self.selection_start.?, self.selection_end.?);
                    const max_index = @max(self.selection_start.?, self.selection_end.?);

                    if(i >= min_index and i < max_index)
                    {
                        e.color = .init(.{1, 1, 1, 0.5});
                    }
                    else
                    {
                        e.color = .init(.{1, 1, 1, 0});
                    }
                }
                else
                {
                    e.color = .init(.{1, 1, 1, 0});
                }
            }

            const cursor = interface.children.items[interface.children.items.len - 1];
            const cursor_quad: *basic.Quad.QuadElement = @ptrCast(@alignCast(cursor.context.?));

            if(self.selection_start != null and self.selection_end != null)
            {
                const ch_index = if(self.selection_start.? == self.ch_data.len) self.selection_start.? - 1 else self.selection_start.?;

                const ch = interface.children.items[ch_index];
                const e: *basic.Quad.QuadElement = @ptrCast(@alignCast(ch.context.?));

                if(self.selection_start == self.selection_end)
                {
                    // Show cursor.
                    var end = e.placement.offset;
                    end.data[0] += e.placement.extension.data[0];

                    cursor_quad.placement.offset = if(self.selection_start.? == self.ch_data.len) end else e.placement.offset;
                    cursor_quad.color = .init(.{1, 1, 1, 1});
                }
                else
                {
                    cursor_quad.color = .init(.{1, 1, 1, 0});
                }
            }
            else
            {
                cursor_quad.color = .init(.{1, 1, 1, 0});
            }
        }

        pub fn tick(context: *anyopaque, input: Container.ElementInput) Container.ElementOutput
        {
            var output: Container.ElementOutput = .{};

            const self: *TextElement = @ptrCast(@alignCast(context));

            const parent_bounds = input.interface.parent.?.draw_bounds;
            const parent_scale = parent_bounds.bounds.scale;

            self.update_text_selection(input);

            const text = input.window.get_text(input.allocator) catch {
                @panic("Failed to allocate memory to get window input text.");
            };
            defer input.allocator.free(text);

            if(self.selection_start != null and self.selection_end != null)
            {
                // The text is selected.
                var detected_input = false;
                if(self.selection_start == self.selection_end)
                {
                    // Cursor, not highlight.
                    if(input.window.get_key(glfw.KeyBackspace) == glfw.Press and self.selection_start.? != 0)
                    {
                        // Backspace, remove character before cursor.
                        if(self.input_timer == 0 or self.input_timer >= 0.5)
                        {
                            self.remove_characters(input, self.selection_start.? - 1, 1) catch {
                                @panic("Failed to allocate memory during text removal.");
                            };

                            self.selection_start.? -= 1;
                            self.selection_end.? -= 1;

                            detected_input = true;
                        }

                        self.input_timer += 1.0 / 60.0;
                    }
                    else if(input.window.get_key(glfw.KeyEnter) == glfw.Press and self.selection_start.? != 0)
                    {
                        // Insert newline at cursor.
                        var newline: [1]u32 = .{'\n'};

                        if(self.input_timer == 0 or self.input_timer >= 0.5)
                        {
                            self.insert_characters(input, self.selection_start.?, &newline) catch {
                                @panic("Failed to allocate memory when inserting characters into text.");
                            };

                            self.selection_start.? += 1;
                            self.selection_end.? += 1;

                            detected_input = true;
                        }

                        self.input_timer += 1.0 / 60.0;
                    }
                    else if(input.window.get_key(glfw.KeyLeft) == glfw.Press and self.selection_start.? != 0)
                    {
                        // Move cursor left.
                        if(self.input_timer == 0 or self.input_timer >= 0.5)
                        {
                            self.selection_start.? -%= 1;
                            self.selection_end.? -%= 1;

                            if(self.selection_start.? > std.math.maxInt(u63))
                            {
                                self.selection_start.? = 0;
                                self.selection_end.? = 0;
                            }

                            detected_input = true;
                        }

                        self.input_timer += 1.0 / 60.0;
                    }
                    else if(input.window.get_key(glfw.KeyRight) == glfw.Press)
                    {
                        // Move cursor right.
                        if(self.input_timer == 0 or self.input_timer >= 0.5)
                        {
                            self.selection_start.? += 1;
                            self.selection_end.? += 1;

                            if(self.selection_start.? > self.ch_data.len)
                            {
                                self.selection_start.? = self.ch_data.len;
                                self.selection_end.? = self.ch_data.len;
                            }

                            detected_input = true;
                        }

                        self.input_timer += 1.0 / 60.0;
                    }
                    else if(text.len > 0)
                    {
                        self.insert_characters(input, self.selection_start.?, text) catch {
                            @panic("Failed to allocate memory when inserting characters into text.");
                        };

                        self.selection_start.? += text.len;
                        self.selection_end.? += text.len;

                        detected_input = true;
                    }
                }
                else
                {
                    // Highlight, not cursor.
                    if(input.window.get_key(glfw.KeyBackspace) == glfw.Press)
                    {
                        // Remove selection.
                        const min_val = @min(self.selection_start.?, self.selection_end.?);
                        const max_val = @max(self.selection_start.?, self.selection_end.?);

                        const length = max_val - min_val;

                        self.remove_characters(input, min_val, length) catch {
                            @panic("Failed to allocate memory during text removal.");
                        };

                        self.selection_start = null;
                        self.selection_end = null;

                        detected_input = true;
                    }
                    else if(input.window.get_key(glfw.KeyEnter) == glfw.Press)
                    {
                        const min_val = @min(self.selection_start.?, self.selection_end.?);
                        const max_val = @max(self.selection_start.?, self.selection_end.?);

                        const length = max_val - min_val;

                        self.remove_characters(input, min_val, length) catch {
                            @panic("Failed to allocate memory during text removal.");
                        };

                        // Replace selection with newline.
                        var newline: [1]u32 = .{'\n'};

                        if(self.input_timer == 0 or self.input_timer >= 0.5)
                        {
                            self.insert_characters(input, min_val, &newline) catch {
                                @panic("Failed to allocate memory when inserting characters into text.");
                            };

                            self.selection_start.? += 1;
                            self.selection_end.? += 1;

                            detected_input = true;
                        }

                        self.input_timer += 1.0 / 60.0;
                    }
                    else if(input.window.get_key(glfw.KeyLeft) == glfw.Press)
                    {
                        // Set cursor position to start of selection.
                        if(self.input_timer == 0 or self.input_timer >= 0.5)
                        {
                            const min_val = @min(self.selection_start.?, self.selection_end.?);

                            self.selection_start.? = min_val;
                            self.selection_end.? = min_val;

                            detected_input = true;
                        }

                        self.input_timer += 1.0 / 60.0;
                    }
                    else if(input.window.get_key(glfw.KeyRight) == glfw.Press)
                    {
                        // Set cursor position to end of selection.
                        if(self.input_timer == 0 or self.input_timer >= 0.5)
                        {
                            const max_val = @max(self.selection_start.?, self.selection_end.?);

                            self.selection_start.? = max_val;
                            self.selection_end.? = max_val;

                            detected_input = true;
                        }

                        self.input_timer += 1.0 / 60.0;
                    }
                    else if(text.len > 0)
                    {
                        // Some other key input detected - check text input.
                        const min_val = @min(self.selection_start.?, self.selection_end.?);
                        const max_val = @max(self.selection_start.?, self.selection_end.?);

                        const length = max_val - min_val;

                        self.remove_characters(input, min_val, length) catch {
                            @panic("Failed to allocate memory during text removal.");
                        };

                        self.insert_characters(input, min_val, text) catch {
                            @panic("Failed to allocate memory when inserting characters into text.");
                        };

                        self.selection_start.? = min_val + text.len;
                        self.selection_end.? = min_val + text.len;

                        detected_input = true;
                    }
                }

                if(detected_input)
                {
                    output.should_rebuild = true;
                    self.should_move_characters = true;
                }
            }

            if(input.window.get_key(glfw.KeyBackspace) == glfw.Release and input.window.get_key(glfw.KeyLeft) == glfw.Release and input.window.get_key(glfw.KeyRight) == glfw.Release
            and input.window.get_key(glfw.KeyEnter) == glfw.Release)
            {
                self.input_timer = 0;
            }

            if((parent_scale.data[0] != self.parent_size.data[0] or parent_scale.data[1] != self.parent_size.data[1]) or self.should_move_characters)
            {
                self.reposition_glyphs(input.interface, parent_scale);
                input.interface.set_refresh(true);

                self.parent_size = parent_scale;
                self.should_move_characters = false;
            }

            return output;
        }

        fn update_text_selection(self: *TextElement, input: Container.ElementInput) void
        {
            const cursor = input.window.get_cursor_pos(true);

            const c_x: f32 = @floatFromInt(cursor.x);
            const c_y: f32 = @floatFromInt(cursor.y);

            const lmb = input.window.get_mouse_button(glfw.MouseButton1) == glfw.Press;

            const prev_selection_start = self.selection_start;
            const prev_selection_end = self.selection_end;

            if(lmb and !self.press_toggle)
            {
                self.selection_start = null;
                self.selection_end = null;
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
                        self.selection_start = null;
                        self.selection_end = null;
                    }
                }
                else
                {
                    if(!self.press_toggle)
                    {
                        self.selection_start = located_index.?;
                        self.selection_end = self.selection_start;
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
        }
    };

    fn get_font_at(feed_data: []FeedData, index: usize) usize
    {
        var font: usize = 0;

        for(0..feed_data.len) |i|
        {
            if(feed_data[i].index > index) return font;
            if(feed_data[i].type == .Font) font = feed_data[i].value;
        }

        return font;
    }

    pub fn get_feed_data(self: Text, allocator: *const std.mem.Allocator) ![]FeedData
    {
        var tags: std.ArrayList(FeedData) = try .initCapacity(allocator.*, 0);
        defer tags.deinit(allocator.*);

        const set_size: FeedData = .{
            .type = .Size,
            .index = 0,
            .value = self.default_text_size
        };

        try tags.append(allocator.*, set_size);

        var i: usize = 0;
        var tag_offset: usize = 0;
        while(i < self.text.items.len) : (i += 1)
        {
            const c = self.text.items[i];
            if(c == 1) // Tag signifier
            {
                for(i + 1..self.text.items.len) |j|
                {
                    if(self.text.items[j] == 1)
                    {
                        ash.print_stdout("Length: {d}\n", .{j - (i + 1)});
                        const length = j - (i + 1);
                        var tag = try self.identify_tag(allocator, i + 1, length);
                        if(tag != null)
                        {
                            tag.?.index -= tag_offset;
                            try tags.append(allocator.*, tag.?);
                        }
                        i = j;
                        tag_offset += length + 2;
                        break;
                    }
                }
            }
        }

        const tags_b = try allocator.alloc(FeedData, tags.items.len);
        @memcpy(tags_b, tags.items);
        return tags_b;
    }

    pub fn get_plain_text(self: Text, allocator: *const std.mem.Allocator) ![]u32
    {
        var text: std.ArrayList(u32) = try .initCapacity(allocator.*, self.text.items.len);
        defer text.deinit(allocator.*);

        var read_mode = false;

        for(self.text.items) |c|
        {
            if(c == 1) // Tag signifier
            {
                read_mode = !read_mode;
                if(!read_mode) continue; // Skips tag end, prevents it from being added to text.
            }

            if(!read_mode)
            {
                text.appendAssumeCapacity(c);
            }
        }

        const text_b = try allocator.alloc(u32, text.items.len);
        @memcpy(text_b, text.items);
        return text_b;
    }

    fn get_size_at(feed_data: []FeedData, index: usize) u32
    {
        var size: u32 = 0;

        for(0..feed_data.len) |i|
        {
            if(feed_data[i].index > index) return size;
            if(feed_data[i].type == .Size) size = @truncate(feed_data[i].value);
        }

        return size;
    }

    fn identify_tag(self: Text, allocator: *const std.mem.Allocator, start: usize, length: usize) !?FeedData
    {
        if(length == 0) return null;

        const u8_buf = try allocator.alloc(u8, length - 1);
        defer allocator.free(u8_buf);

        for(0..length - 1) |i|
        {
            u8_buf[i] = @truncate(self.text.items[start + i + 1]);
        }

        ash.print_stdout("STR: {s}\n", .{u8_buf});

        switch(self.text.items[start])
        {
            's' => {
                return .{
                    .type = .Size,
                    .index = start - 1,
                    .value = try std.fmt.parseInt(usize, u8_buf, 10)
                };
            },
            'f' => {
                return .{
                    .type = .Font,
                    .index = start - 1,
                    .value = try std.fmt.parseInt(usize, u8_buf, 10)
                };
            },
            else => { return null; }
        }
    }

    pub fn new_element(self: Text, allocator: *const std.mem.Allocator) !*Element
    {
        const fd = try self.get_feed_data(allocator);
        const text = try self.get_plain_text(allocator);

        const ch_data = try allocator.alloc(CharacterData, text.len);

        var context = try allocator.create(TextElement);
        context.* = .{
            .enabled = self.enabled,
            .fonts = self.fonts,
            .text = text,
            .ch_data = ch_data,
            .feed_data = fd,
            .parent_size = .init(.{0, 0}),
            .selection_start = null,
            .selection_end = null,
            .press_toggle = false,
            .should_move_characters = true,
            .input_timer = 0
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
            const code: u32 = if(c == '\n') ' ' else c;

            const fi = Text.get_font_at(fd, i);
            const si = Text.get_size_at(fd, i);

            ash.print_stdout("{d}: {d}, {d}\n", .{i, fi, si});

            const next_character = try self.fonts[fi].request(code, si);
            const sa = next_character.suballocation;

            context.ch_data[i] = .{
                .x = undefined,
                .y = undefined,
                .size = @floatFromInt(si),
                .advance = @floatFromInt(next_character.advance),
                .offset_x = @floatFromInt(next_character.bearing_x),
                .offset_y = @as(f32, sa.scl_y * ui.Container.ATLAS_IMAGE_SIZE) - @as(f32, @floatFromInt(next_character.bearing_y))
            };

            const backing_quad: basic.Quad = .{
                .enabled = true,
                .color = .init(.{1, 1, 1, 0}),
                .placement = .{
                    .extension = .init(.{context.ch_data[i].advance, @floatFromInt(si)})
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

        const cursor_quad: basic.Quad = .{
            .enabled = true,
            .color = .init(.{1, 1, 1, 0}),
            .placement = .{
                .extension = .init(.{3, @floatFromInt(fd[0].value)})
            }
        };

        const cursor_e = try cursor_quad.new_element(allocator);

        try element.add(allocator, cursor_e);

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
