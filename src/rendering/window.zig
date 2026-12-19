const std = @import("std");
const root = @import("../root.zig");

const glfw = @import("glfw");
const vk = @import("vulkan");

var scroll_x: f64 = 0;
var scroll_y: f64 = 0;

const vkui = @import("../utils/vkui.zig");

const Container = vkui.Container;
const ContainerInputData = vkui.ContainerInputData;

pub const WindowBuffer = struct
{
    window: *Window,

    text_buffer_cap: u16 = 0,
    text_buffer: [256]u32 = undefined,

    key_buffer_cap: u16 = 0,
    key_buffer: [256]u32 = undefined
};

pub var windows: std.ArrayList(WindowBuffer) = undefined;

fn window_scroll_callback(win: *c_long, x: f64, y: f64) callconv(.c) void
{
    for(windows.items) |w|
    {
        const window = w.window;
        if(window.glfw_handle == win)
        {
            window.scroll.x += x;
            window.scroll.y += y;
            break;
        }
    }
}

fn window_text_callback(win: *c_long, codepoint: c_uint) callconv(.c) void
{
    for(windows.items) |*w|
    {
        const window = w.window;
        if(window.glfw_handle == win and w.text_buffer_cap < 256)
        {
            w.text_buffer[w.text_buffer_cap] = @intCast(codepoint);
            w.text_buffer_cap += 1;
            break;
        }
    }
}

fn window_key_callback(win: *c_long, key: c_int, scancode: c_int, action: c_int, mods: c_int) callconv(.c) void
{
    _ = scancode;
    _ = mods;

    for(windows.items) |*w|
    {
        const window = w.window;
        if(window.glfw_handle == win and w.text_buffer_cap < 256 and (action == glfw.Press or action == glfw.Repeat))
        {
            w.key_buffer[w.key_buffer_cap] = @intCast(key);
            w.key_buffer_cap += 1;
            break;
        }
    }
}

/// Deinitializes the window input manager. Called when ashbloom is deinitialized.
pub fn deinit_manager(allocator: *const std.mem.Allocator) void
{
    windows.deinit(allocator.*);
}

/// Initializes the window input manager. Called when ashbloom is initialized.
pub fn init_manager(allocator: *const std.mem.Allocator) !void
{
    windows = try .initCapacity(allocator.*, 0);
}

/// Adds a window to the input manager.
pub fn add_window_to_input_manager(allocator: *const std.mem.Allocator, window: *Window) !void
{
    const entry = try windows.addOne(allocator.*);

    entry.* = .{
        .window = window,
        .key_buffer = undefined,
        .key_buffer_cap = 0,
        .text_buffer = undefined,
        .text_buffer_cap = 0
    };
}

/// Contains information about a window. Currently, ashbloom primarily only supports 1 window, so certain input features will not work across multiple windows.
pub const Window = struct
{
    /// GLFW handle, used for calling GLFW functions like setInputMode.
    glfw_handle: *c_long,

    /// Amount of scroll detected.
    scroll: OffsetF64,

    pub const OffsetF64 = struct
    {
        x: f64,
        y: f64
    };

    /// Destroys the window. Used in place of deinit-ing.
    pub fn destroy(self: Window) void
    {
        glfw.destroyWindow(self.glfw_handle);
    }

    /// Returns an 8-bitset with each bit corresponding to each mouse button. GLFW supports up to 8 mouse button inputs.
    pub fn get_all_mouse_buttons(self: Window) u8
    {
        var mouse_buttons: u8 = 0;

        for(0..8) |i|
        {
            mouse_buttons |= if(self.get_mouse_button(glfw.MouseButton1 + @as(c_int, @truncate(@as(isize, @bitCast(i))))) == glfw.Press)
                (@as(u8, 1) << @truncate(i)) else 0;
        }

        return mouse_buttons;
    }

    /// Returns the cursor position relative to the window. If "left_handed" is true, the bottom of the window is 0, otherwise it's the top.
    pub fn get_cursor_pos(self: Window, left_handed: bool) vk.Offset2D
    {
        const window_size = self.get_framebuffer_size();

        var cursor_x: f64 = undefined;
        var cursor_y: f64 = undefined;

        glfw.getCursorPos(self.glfw_handle, &cursor_x, &cursor_y);

        if(left_handed)
        {
            cursor_y *= -1;
            cursor_y += @as(f64, @floatFromInt(window_size.height));
        }

        return .{
            .x = @intFromFloat(cursor_x),
            .y = @intFromFloat(cursor_y)
        };
    }

    /// Returns the framebuffer size as a vk.Extent2D.
    pub fn get_framebuffer_size(self: Window) vk.Extent2D
    {
        var w: c_int = undefined;
        var h: c_int = undefined;

        glfw.getFramebufferSize(self.glfw_handle, &w, &h);

        return .{
            .width = @intCast(w),
            .height = @intCast(h)
        };
    }

    /// Returns the GLFW KeyState of the `key`.
    pub fn get_key(self: Window, key: glfw.Key) glfw.KeyState
    {
        return glfw.getKey(self.glfw_handle, key);
    }

    /// Returns the GLFW KeyState of the `button`.
    pub fn get_mouse_button(self: Window, button: glfw.Mouse) glfw.KeyState
    {
        return glfw.getMouseButton(self.glfw_handle, button);
    }

    /// Returns the amount of scroll input this window has detected since the last call to `get_scroll`.
    pub fn get_scroll(self: *Window) OffsetF64
    {
        const scroll = self.scroll;

        self.scroll.x = 0;
        self.scroll.y = 0;

        return scroll;
    }

    /// Returns the amount of text input this window has detected since the last call to `get_text`, up to the cap (256 characters).
    pub fn get_text(self: *Window, allocator: *const std.mem.Allocator) ![]u32
    {
        for(0..windows.items.len) |i|
        {
            if(windows.items[i].window.glfw_handle == self.glfw_handle)
            {
                if(windows.items[i].text_buffer_cap != 0)
                {
                    const characters = try allocator.alloc(u32, windows.items[i].text_buffer_cap);
                    windows.items[i].text_buffer_cap = 0;

                    @memcpy(characters, windows.items[i].text_buffer[0..characters.len]);
                    return characters;
                }
                break;
            }
        }

        return &.{};
    }

    /// Initializes the window.
    pub fn init(width: u32, height: u32, title: [*:0]const u8) !Window
    {
        const w: c_int = @intCast(width);
        const h: c_int = @intCast(height);

        const window_handle = try glfw.createWindow(w, h, title, null, null);

        _ = glfw.setKeyCallback(window_handle, window_key_callback);
        _ = glfw.setScrollCallback(window_handle, window_scroll_callback);
        _ = glfw.setCharCallback(window_handle, window_text_callback);

        return .{
            .glfw_handle = window_handle,
            .scroll = .{
                .x = 0,
                .y = 0
            }
        };
    }

    /// Returns true if the window should close. Usually used as the condition for a game, application, or draw loop.
    pub fn should_close(self: Window) bool
    {
        return glfw.windowShouldClose(self.glfw_handle);
    }
};
