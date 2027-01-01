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

/// Holds a string of unicode characters, as well as changes to the text feed (such as font or text size changes).
pub const Text = struct
{
    characters: []u21,
    feed: []FeedData,

    pub const TextError = error
    {
        TagDoesntEnd,
        InvalidTagData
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

    pub fn copy(self: Text, allocator: *const std.mem.Allocator) !Text
    {
        const characters = try allocator.alloc(u21, self.characters.len);
        const feed = try allocator.alloc(FeedData, self.feed.len);

        @memcpy(characters, self.characters);
        @memcpy(feed, self.feed);

        return .{
            .characters = characters,
            .feed = feed
        };
    }

    pub fn deinit(self: *Text, allocator: *const std.mem.Allocator) void
    {
        allocator.free(self.characters);
        allocator.free(self.feed);
    }

    pub fn from_u8(allocator: *const std.mem.Allocator, str: []const u8, default_size: u32) !Text
    {
        var tag_starts: std.ArrayList(usize) = try .initCapacity(allocator.*, 0);
        var tag_sizes: std.ArrayList(usize) = try .initCapacity(allocator.*, 0);

        var feeds: std.ArrayList(FeedData) = try .initCapacity(allocator.*, 0);

        defer {
            tag_starts.deinit(allocator.*);
            tag_sizes.deinit(allocator.*);

            feeds.deinit(allocator.*);
        }

        try feeds.append(allocator.*, .{
            .type = .Size,
            .index = 0,
            .value = default_size
        });

        var tag_offset: usize = 0;

        for(0..str.len - 2) |i|
        {
            const str_b = str[i..i + 2];
            if(std.mem.eql(u8, "/?", str_b))
            {
                try tag_starts.append(allocator.*, i);
                var tag_length: usize = 2;

                var found_tag_end = false;
                for(i + 2..str.len) |j|
                {
                    if(str[j] == '/')
                    {
                        tag_length = (j - i) + 1;
                        found_tag_end = true;
                        break;
                    }
                }

                if(!found_tag_end) return TextError.TagDoesntEnd;

                const tag_header_index = i + 2;
                if(tag_length >= 3)
                {
                    switch(str[tag_header_index])
                    {
                        'f' => {
                            // Font change.
                            const num_s = str[tag_header_index + 1..i + tag_length - 1];
                            const font = std.fmt.parseInt(usize, num_s, 10) catch return TextError.InvalidTagData;

                            try feeds.append(allocator.*, .{
                                .type = .Font,
                                .index = i - tag_offset,
                                .value = font
                            });
                        },
                        's' => {
                            // Size change.
                            const num_s = str[tag_header_index + 1..i + tag_length - 1];
                            const size = std.fmt.parseInt(usize, num_s, 10) catch return TextError.InvalidTagData;

                            try feeds.append(allocator.*, .{
                                .type = .Size,
                                .index = i - tag_offset,
                                .value = size
                            });
                        },
                        else => {}
                    }
                }

                try tag_sizes.append(allocator.*, tag_length);
                tag_offset += tag_length;
            }
        }

        const characters = try allocator.alloc(u21, str.len - tag_offset);

        var ch_index: usize = 0;
        var tag_index: usize = 0;
        var remaining_tag_length: usize = 0;
        for(0..str.len) |i|
        {
            if(tag_index < tag_starts.items.len and tag_starts.items[tag_index] == i)
            {
                remaining_tag_length = tag_sizes.items[tag_index];
                tag_index += 1;
            }

            if(remaining_tag_length == 0)
            {
                characters[ch_index] = str[i];
                ch_index += 1;
            }
            else
            {
                remaining_tag_length -= 1;
            }
        }

        const feed_buf = try allocator.alloc(FeedData, feeds.items.len);
        @memcpy(feed_buf, feeds.items);

        return .{
            .characters = characters,
            .feed = feed_buf
        };
    }
};

pub const UIText = struct
{
    enabled: bool,
    fonts: []const *ash.ui.Font,
    text: Text,
    default_text_size: u32,

    pub const TextElement = struct
    {
        enabled: bool,
        fonts: []const *ash.ui.Font,

        text: Text,
        ch_data: []CharacterData,
        default_text_size: u32,

        parent_size: Vec(f32, 2),

        selection_start: ?usize,
        selection_end: ?usize,

        should_move_characters: bool,
        press_toggle: bool,

        input_timer: f32,
        cursor_timer: f32,

        pub const CharacterData = struct
        {
            x: f32,
            y: f32,
            size: f32,
            advance: f32,
            offset_x: f32,
            offset_y: f32
        };

        pub fn deinit(context: *anyopaque, allocator: *const std.mem.Allocator) void
        {
            const self: *TextElement = @ptrCast(@alignCast(context));

            allocator.free(self.ch_data);
            self.text.deinit(allocator);
            allocator.destroy(self);
        }

        fn get_font_at(self: TextElement, index: usize) usize
        {
            var font: usize = 0;

            for(0..self.text.feed.len) |i|
            {
                if(self.text.feed[i].index > index) return font;
                if(self.text.feed[i].type == .Font) font = self.text.feed[i].value;
            }

            return font;
        }

        pub fn get_placement(_: *anyopaque) Placement
        {
            return .{
                .scale = .init(.{1, 1})
            };
        }

        fn get_size_at(self: TextElement, index: usize) u32
        {
            var size: u32 = 0;

            for(0..self.text.feed.len) |i|
            {
                if(self.text.feed[i].index > index) return size;
                if(self.text.feed[i].type == .Size) size = @truncate(self.text.feed[i].value);
            }

            return size;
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

        pub fn insert_characters(self: *TextElement, input: Container.ElementInput, index: usize, characters: []u21) !void
        {
            const text = try input.allocator.alloc(u21, self.text.characters.len + characters.len);
            const ch_data = try input.allocator.alloc(CharacterData, self.ch_data.len + characters.len);

            @memcpy(text[0..index], self.text.characters[0..index]);
            @memcpy(text[index..index + characters.len], characters);
            @memcpy(text[index + characters.len..], self.text.characters[index..]);

            @memcpy(ch_data[0..index], self.ch_data[0..index]);
            @memcpy(ch_data[index + characters.len..], self.ch_data[index..]);

            for(self.text.feed) |*f|
            {
                if(f.index > index)
                {
                    f.index += characters.len;
                }
            }

            for(0..characters.len) |i|
            {
                const ch: u21 = if(characters[i] == '\n') ' ' else characters[i];

                const fi = self.get_font_at(index);
                const si = self.get_size_at(index);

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

            input.allocator.free(self.text.characters);
            input.allocator.free(self.ch_data);

            self.text.characters = text;
            self.ch_data = ch_data;
        }

        pub fn remove_characters(self: *TextElement, input: Container.ElementInput, start: usize, length: usize) !void
        {
            if(length == 0) return;

            var current_feed_index: usize = 0;
            for(0..self.text.feed.len) |_|
            {
                current_feed_index += 1;
                if(current_feed_index == self.text.feed.len or self.text.feed[current_feed_index].index > start) break;
            }

            for(current_feed_index..self.text.feed.len) |i|
            {
                self.text.feed[i].index -|= length;
                if(self.text.feed[i].index < start) self.text.feed[i].index = start;
            }

            var last_feed_at_start: ?usize = null;
            for(current_feed_index..self.text.feed.len) |i|
            {
                if(self.text.feed[i].index == start)
                {
                    last_feed_at_start = i;
                }
            }

            if(last_feed_at_start != null)
            {
                const num_to_remove = last_feed_at_start.? - current_feed_index;
                if(num_to_remove > 0)
                {
                    const new_feed = try input.allocator.alloc(Text.FeedData, self.text.feed.len - num_to_remove);

                    @memcpy(new_feed[0..current_feed_index], self.text.feed[0..current_feed_index]);
                    @memcpy(new_feed[current_feed_index..], self.text.feed[current_feed_index + num_to_remove..]);

                    input.allocator.free(self.text.feed);
                    self.text.feed = new_feed;
                }
            }

            const new_len = self.ch_data.len - length;

            const new_text = try input.allocator.alloc(u21, new_len);
            const new_ch_data = try input.allocator.alloc(CharacterData, new_len);

            @memcpy(new_text[0..start], self.text.characters[0..start]);
            @memcpy(new_text[start..new_len], self.text.characters[start + length..self.ch_data.len]);

            @memcpy(new_ch_data[0..start], self.ch_data[0..start]);
            @memcpy(new_ch_data[start..new_len], self.ch_data[start + length..self.ch_data.len]);

            input.allocator.free(self.text.characters);
            input.allocator.free(self.ch_data);

            self.text.characters = new_text;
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
            var max_size: f32 = 0;

            while(text_index < self.ch_data.len) : (text_index += 1)
            {
                const i = text_index;

                const ch = &self.ch_data[i];
                ch.x = cur_x + ch.offset_x;
                ch.y = cur_y - ch.offset_y;

                if(ch.size > max_size) max_size = ch.size;

                cur_x += ch.advance;
                const proj_x = if(i == self.ch_data.len - 1) cur_x else cur_x + self.ch_data[i + 1].advance;

                if(self.text.characters[i] == ' ' or self.text.characters[i] == '\n')
                {
                    last_line_break = i;
                    encountered_space = true;
                }
                else if(!encountered_space)
                {
                    last_line_break = i;
                }

                if(i == self.ch_data.len - 1 or (scale.data[0] != 0 and (proj_x >= scale.data[0] or self.text.characters[i] == '\n')))
                {
                    cur_x = 0;
                    cur_y -= max_size;
                    height += max_size;

                    for(line_start..i + 1) |j|
                    {
                        self.ch_data[j].y = cur_y - self.ch_data[j].offset_y;
                    }

                    text_index = if(last_line_break == line_start or i == self.ch_data.len - 1) text_index else last_line_break;
                    line_start = text_index;

                    max_size = 0;
                }
            }

            for(0..self.ch_data.len) |i|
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
                if(self.ch_data.len == 0)
                {
                    cursor_quad.placement.offset = .init(.{0, 0});
                    cursor_quad.placement.extension.data[1] = @floatFromInt(self.default_text_size);

                    cursor_quad.color = .init(.{1, 1, 1, if(self.cursor_timer >= 0.5) 0 else 1});
                }
                else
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
                        cursor_quad.placement.extension.data[1] = self.ch_data[ch_index].size;

                        cursor_quad.color = .init(.{1, 1, 1, if(self.cursor_timer >= 0.5) 0 else 1});
                    }
                    else
                    {
                        cursor_quad.color = .init(.{1, 1, 1, 0});
                    }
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

            var detected_input = false;
            if(self.selection_start != null and self.selection_end != null)
            {
                // The text is selected.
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
                        var newline: [1]u21 = .{'\n'};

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
                        var newline: [1]u21 = .{'\n'};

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

            var cursor_blink = false;
            if(self.selection_start != null and self.selection_start.? == self.selection_end.?)
            {
                const below_half = self.cursor_timer < 0.5;
                self.cursor_timer += 1.0 / 60.0;
                if(self.cursor_timer >= 1)
                {
                    self.cursor_timer -= 1;
                    cursor_blink = true;
                }
                else if(self.cursor_timer >= 0.5 and below_half)
                {
                    cursor_blink = true;
                }

                if(detected_input)
                {
                    // detected_input will cause a refresh anyway, so it doesn't matter if we set cursor_blink here.
                    self.cursor_timer = 0;
                }
            }

            if(input.window.get_key(glfw.KeyBackspace) == glfw.Release and input.window.get_key(glfw.KeyLeft) == glfw.Release and input.window.get_key(glfw.KeyRight) == glfw.Release
            and input.window.get_key(glfw.KeyEnter) == glfw.Release)
            {
                self.input_timer = 0;
            }

            if((parent_scale.data[0] != self.parent_size.data[0] or parent_scale.data[1] != self.parent_size.data[1]) or self.should_move_characters or cursor_blink)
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

            if(input.interface.point_is_within_element(.init(.{c_x, c_y})))
            {
                if(lmb)
                {
                    var located_index: ?usize = null;
                    var min_distance: f32 = 9999999;

                    if(self.ch_data.len > 0)
                    {
                        for(0..input.interface.children.items.len) |i|
                        {
                            const ce = input.interface.children.items[i];

                            if(ce.point_is_within_element(.init(.{c_x, c_y})))
                            {
                                located_index = i;
                                break;
                            }
                            else
                            {
                                const db = ce.draw_bounds.bounds;
                                const ch_center: Vec(f32, 2) = .init(.{db.position.data[0] + db.scale.data[0] / 2, db.position.data[1] + db.scale.data[1]});

                                const diff_x = ch_center.data[0] - c_x;
                                const diff_y = ch_center.data[1] - c_y;

                                const distance = std.math.sqrt(diff_x * diff_x + diff_y * diff_y);
                                if(distance < min_distance)
                                {
                                    min_distance = distance;
                                    located_index = i;
                                }
                            }
                        }
                    }
                    else
                    {
                        located_index = 0;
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

    fn get_font_at(self: UIText, index: usize) usize
    {
        var font: usize = 0;

        for(0..self.text.feed.len) |i|
        {
            if(self.text.feed[i].index > index) return font;
            if(self.text.feed[i].type == .Font) font = self.text.feed[i].value;
        }

        return font;
    }

    fn get_size_at(self: UIText, index: usize) u32
    {
        var size: u32 = 0;

        for(0..self.text.feed.len) |i|
        {
            if(self.text.feed[i].index > index) return size;
            if(self.text.feed[i].type == .Size) size = @truncate(self.text.feed[i].value);
        }

        return size;
    }

    pub fn new_element(self: UIText, allocator: *const std.mem.Allocator) !*Element
    {
        const ch_data = try allocator.alloc(TextElement.CharacterData, self.text.characters.len);

        var context = try allocator.create(TextElement);
        context.* = .{
            .enabled = self.enabled,
            .fonts = self.fonts,
            .text = try self.text.copy(allocator),
            .ch_data = ch_data,
            .default_text_size = self.default_text_size,
            .parent_size = .init(.{0, 0}),
            .selection_start = null,
            .selection_end = null,
            .press_toggle = false,
            .should_move_characters = true,
            .input_timer = 0,
            .cursor_timer = 0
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

        for(self.text.characters, 0..) |c, i|
        {
            const code: u32 = if(c == '\n') ' ' else c;

            const fi = self.get_font_at(i);
            const si = self.get_size_at(i);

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
                .extension = .init(.{3, @floatFromInt(self.text.feed[0].value)})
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
