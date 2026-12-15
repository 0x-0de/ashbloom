const std = @import("std");

const vk = @import("vulkan");

const VkInterface = @import("../rendering//vkcontext.zig").VkInterface;

const vk_memory = @import("vkmemory.zig");
const VulkanAllocator = vk_memory.VulkanAllocator;

const commands = @import("../rendering/commands.zig");

const ImageLoadError = error
{
    InvalidFileType,
    MissingFormat,
    InvalidData
};

const ImageTransitionError = error
{
    UnsupportedOldLayout,
    UnsupportedNewLayout
};

/// Load a .bmp image, and return its data as a slice.
pub fn load_bmp_image(allocator: *const std.mem.Allocator, path: [*:0]const u8, image_width: *u32, image_height: *u32) ![]u8
{
    var io: std.Io.Threaded = .init(allocator.*, .{});
    defer io.deinit();

    const cwd = std.Io.Dir.cwd();
    const path_slice = std.mem.span(path);
    
    var dummy_buffer: [1]u8 = undefined;
    
    const file = try cwd.openFile(io.io(), path_slice, .{.mode = .read_only});
    var file_reader = file.reader(io.io(), @ptrCast(&dummy_buffer));

    const bitmap_header = try file_reader.interface.readAlloc(allocator.*, 18);

    if(bitmap_header[0] != 'B' or bitmap_header[1] != 'M')
    {
        return ImageLoadError.InvalidFileType;
    }

    var data_offset: u32 = undefined;
    @memcpy(@as(*[4]u8, @ptrCast(&data_offset)), bitmap_header.ptr + 10);

    var header_size: u32 = undefined;
    @memcpy(@as(*[4]u8, @ptrCast(&header_size)), bitmap_header.ptr + 14);

    if(header_size != 124)
    {
        return ImageLoadError.InvalidFileType;
    }

    allocator.free(bitmap_header);
    const header = try file_reader.interface.readAlloc(allocator.*, 36);

    @memcpy(@as(*[4]u8, @ptrCast(image_width)), header.ptr);
    @memcpy(@as(*[4]u8, @ptrCast(image_height)), header.ptr + 4);

    var color_planes: u16 = undefined;
    @memcpy(@as(*[2]u8, @ptrCast(&color_planes)), header.ptr + 8);

    if(color_planes != 1) return ImageLoadError.InvalidData;

    var bit_depth: u16 = undefined;
    @memcpy(@as(*[2]u8, @ptrCast(&bit_depth)), header.ptr + 10);

    var compression: u32 = undefined;
    @memcpy(@as(*[4]u8, @ptrCast(&compression)), header.ptr + 12);

    allocator.free(header);

    try file_reader.seekTo(data_offset);

    var image_data = try file_reader.interface.allocRemaining(allocator.*, .unlimited);

    const bytes_per_pixel = bit_depth / 8;
    std.debug.assert(bytes_per_pixel > 0 and bytes_per_pixel <= 4);

    var pixel_offset: usize = 0;

    while(pixel_offset < image_data.len) : (pixel_offset += bytes_per_pixel)
    {
        switch(bytes_per_pixel)
        {
            1 => {},
            2 => {
                const v_a = image_data[pixel_offset    ];
                const v_b = image_data[pixel_offset + 1];

                image_data[pixel_offset    ] = v_b;
                image_data[pixel_offset + 1] = v_a;
            },
            3 => {
                const v_a = image_data[pixel_offset    ];
                const v_b = image_data[pixel_offset + 1];
                const v_c = image_data[pixel_offset + 2];

                image_data[pixel_offset    ] = v_c;
                image_data[pixel_offset + 1] = v_b;
                image_data[pixel_offset + 2] = v_a;
            },
            else => {
                const v_a = image_data[pixel_offset    ];
                const v_b = image_data[pixel_offset + 1];
                const v_c = image_data[pixel_offset + 2];
                const v_d = image_data[pixel_offset + 3];

                image_data[pixel_offset    ] = v_c;
                image_data[pixel_offset + 1] = v_b;
                image_data[pixel_offset + 2] = v_a;
                image_data[pixel_offset + 3] = v_d;
            }
        }
    }

    return image_data;
}

/// Creates an image view using a 2D image.
pub fn create_image_view_2d(interface: *VkInterface, image: vk.Image, format: vk.Format) !vk.ImageView
{
    const info_image_view: vk.ImageViewCreateInfo = .{
        .image = image,
        .view_type = .@"2d",
        .format = format,
        .components = .{
            .r = .identity,
            .g = .identity,
            .b = .identity,
            .a = .identity
        },
        .subresource_range = .{
            .aspect_mask = .{
                .color = true
            },
            .base_mip_level = 0,
            .level_count = 1,
            .base_array_layer = 0,
            .layer_count = 1
        }
    };

    const image_view = try interface.device.createImageView(&info_image_view, null);

    return image_view;
}

pub fn create_sampler_2d_linear_repeat_no_mipmap(interface: *VkInterface) !vk.Sampler
{
    const info_sampler: vk.SamplerCreateInfo = .{
        .mag_filter = .linear,
        .min_filter = .linear,
        .address_mode_u = .repeat,
        .address_mode_v = .repeat,
        .address_mode_w = .repeat,
        .anisotropy_enable = .false,
        .max_anisotropy = 1,
        .border_color = .int_opaque_black,
        .unnormalized_coordinates = .false,
        .compare_enable = .false,
        .compare_op = .always,
        .mipmap_mode = .linear,
        .mip_lod_bias = 0,
        .min_lod = 0,
        .max_lod = 0,
    };

    const sampler = try interface.device.createSampler(&info_sampler, null);
    return sampler;
}

/// Handles transitioning image layouts, used during image transitions in memory.
pub fn transition_vulkan_image_layout(interface: *VkInterface, image: vk.Image, image_format: vk.Format, old_layout: vk.ImageLayout, new_layout: vk.ImageLayout,
command_pool: vk.CommandPool, transfer_queue: vk.Queue) !void
{
    // Tutorial specified this should be a part of the function... but we're not currently using it.
    _ = image_format;

    const command_buffer = try commands.begin_single_time_command_buffer(interface, command_pool);

    var pipeline_barrier: vk.ImageMemoryBarrier = .{
        .old_layout = old_layout,
        .new_layout = new_layout,
        .src_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
        .dst_queue_family_index = vk.QUEUE_FAMILY_IGNORED,
        .image = image,
        .subresource_range = .{
            .aspect_mask = .{
                .color = true
            },
            .base_mip_level = 0,
            .level_count = 1,
            .base_array_layer = 0,
            .layer_count = 1
        },

        // These two are handled below.
        .src_access_mask = .{}, 
        .dst_access_mask = .{}
    };

    var src_stage: vk.PipelineStageFlags = undefined;
    var dst_stage: vk.PipelineStageFlags = undefined;

    if(old_layout == .undefined)
    {
        // General case - we don't care about the old layout at all.

        if(new_layout == .transfer_dst_optimal)
        {
            pipeline_barrier.src_access_mask = .{};
            pipeline_barrier.dst_access_mask = .{
                .transfer_write = true
            };

            src_stage = .{
                .top_of_pipe = true
            };
            dst_stage = .{
                .transfer = true
            };
        }
        else if(new_layout == .transfer_src_optimal)
        {
            pipeline_barrier.src_access_mask = .{};
            pipeline_barrier.dst_access_mask = .{
                .transfer_read = true
            };

            src_stage = .{
                .top_of_pipe = true
            };
            dst_stage = .{
                .transfer = true
            };
        }
    }
    else if(old_layout == .transfer_dst_optimal)
    {
        // More specific case - we've just transfered the data to this image, and now we need to figure out what said data will be used for.

        if(new_layout == .shader_read_only_optimal)
        {
            pipeline_barrier.src_access_mask = .{
                .transfer_write = true
            };
            pipeline_barrier.dst_access_mask = .{
                .shader_read = true
            };

            src_stage = .{
                .transfer = true
            };
            dst_stage = .{
                .fragment_shader = true
            };
        }
    }

    interface.device.cmdPipelineBarrier(command_buffer, src_stage, dst_stage, .{}, null, null, &.{ pipeline_barrier });

    try commands.end_and_submit_single_time_command_buffer(interface, command_pool, command_buffer, transfer_queue);
}

/// This struct holds a VulkanImageAllocation, ImageView, and Sampler, to be used for rendering textures.
pub const Texture2D = struct
{
    interface: *VkInterface,
    vk_allocator: *VulkanAllocator,

    image: VulkanAllocator.VulkanImageAllocation = undefined,
    image_view: ?vk.ImageView,

    sampler: ?vk.Sampler,

    width: u32,
    height: u32,

    pub fn deinit(self: *Texture2D) void
    {
        if(self.sampler != null) self.interface.device.destroySampler(self.sampler.?, null);
        if(self.image_view != null) self.interface.device.destroyImageView(self.image_view.?, null);
        self.vk_allocator.free_image(self.image);
    }

    pub fn init_buffer(interface: *VkInterface, vk_allocator: *VulkanAllocator, comptime T: type, buffer: []T, width: u32, height: u32, format: vk.Format,
    usage: vk_memory.VulkanAllocatorUsage) !Texture2D
    {
        var image_data: []u8 = undefined;

        if(T != u8)
        {
            image_data = @as([*]u8, @ptrCast(buffer))[0..buffer.len * @sizeOf(T)];
        }
        else
        {
            image_data = buffer;
        }

        const image = try vk_allocator.alloc_image_2d(image_data, width, height, format, usage);

        var image_view: ?vk.ImageView = null;
        var sampler: ?vk.Sampler = null;

        if(usage == .Texture)
        {
            image_view = try create_image_view_2d(interface, image.image, format);
            sampler = try create_sampler_2d_linear_repeat_no_mipmap(interface);
        }

        return .{
            .interface = interface,
            .vk_allocator = vk_allocator,
            .width = width,
            .height = height,
            .image = image,
            .image_view = image_view,
            .sampler = sampler
        };
    }

    pub fn init(interface: *VkInterface, vk_allocator: *VulkanAllocator, path: [*:0]const u8, usage: vk_memory.VulkanAllocatorUsage) !Texture2D
    {
        var image_width: u32 = undefined;
        var image_height: u32 = undefined;

        const image_data = try load_bmp_image(interface.allocator, path, &image_width, &image_height);
        const texture = try Texture2D.init_buffer(interface, vk_allocator, u8, image_data, image_width, image_height,
        .a8b8g8r8_srgb_pack32, usage);

        interface.allocator.free(image_data);

        return texture;
    }
};

pub const TextureAtlasError = error
{
    OutOfRange,
    OutOfSpace
};

/// A TextureAltas is a "dynamic" texture sheet, which can store and discard smaller textures.
pub const TextureAtlas2D = struct
{
    interface: *VkInterface,
    vk_allocator: *VulkanAllocator,

    image: VulkanAllocator.VulkanImageAllocation,
    image_view: vk.ImageView,

    sampler: vk.Sampler,

    width: vk.DeviceSize,
    height: vk.DeviceSize,

    map_texels_used: [][]bool,

    pub const TextureSuballocation = struct
    {
        pos_x: f32,
        pos_y: f32,
        scl_x: f32,
        scl_y: f32
    };

    pub fn add_texture(self: *TextureAtlas2D, texture: *Texture2D) !TextureSuballocation
    {
        const image_subresource: vk.ImageSubresourceLayers = .{
            .aspect_mask = .{
                .color = true
            },
            .mip_level = 0,
            .base_array_layer = 0,
            .layer_count = 1
        };

        var found_space: bool = false;

        var tex_offset_x: u32 = 0;
        var tex_offset_y: u32 = 0;

        for(0..self.map_texels_used.len) |i|
        {
            if(found_space) break;

            for(0..self.map_texels_used[i].len) |j|
            {
                if(i + texture.width >= self.width or j + texture.height >= self.height) continue;
                
                found_space = true;

                if(!self.map_texels_used[i][j])
                {
                    for(0..texture.width) |x|
                    {
                        if(!found_space) break;

                        for(0..texture.height) |y|
                        {
                            if(self.map_texels_used[i + x][j + y])
                            {
                                found_space = false;
                                break;
                            }
                        }
                    }

                    if(found_space)
                    {
                        tex_offset_x = @truncate(i);
                        tex_offset_y = @truncate(j);
                        break;
                    }
                }
                else
                {
                    found_space = false;
                }
            }
        }

        if(!found_space)
        {
            return TextureAtlasError.OutOfSpace;
        }

        for(0..texture.width) |i|
        {
            for(0..texture.height) |j|
            {
                self.map_texels_used[tex_offset_x + i][tex_offset_y + j] = true;
            }
        }

        try transition_vulkan_image_layout(self.interface, self.image.image, .a8b8g8r8_uint_pack32, .undefined, 
        .transfer_dst_optimal, self.vk_allocator.staging_command_pool.*, self.vk_allocator.staging_queue.*);

        try vk_memory.copy_image(self.interface, texture.image.image, self.image.image, .transfer_src_optimal, 
        .transfer_dst_optimal, self.vk_allocator.staging_command_pool.*, self.vk_allocator.staging_queue.*, 
        .{.x = 0, .y = 0, .z = 0}, .{.x = @bitCast(tex_offset_x), .y = @bitCast(tex_offset_y), .z = 0},
        .{.width = texture.width, .height = texture.height, .depth = 1}, image_subresource, image_subresource);

        try transition_vulkan_image_layout(self.interface, self.image.image, .a8b8g8r8_uint_pack32, .transfer_dst_optimal, 
        .shader_read_only_optimal, self.vk_allocator.staging_command_pool.*, self.vk_allocator.staging_queue.*);

        const f_width = @as(f32, @floatFromInt(self.width));
        const f_height = @as(f32, @floatFromInt(self.height));

        return .{
            .pos_x = @as(f32, @floatFromInt(tex_offset_x)) / f_width,
            .pos_y = @as(f32, @floatFromInt(tex_offset_y)) / f_height,
            .scl_x = @as(f32, @floatFromInt(texture.width)) / f_width,
            .scl_y = @as(f32, @floatFromInt(texture.height)) / f_height
        };
    }
    
    pub fn deinit(self: *TextureAtlas2D) void
    {
        self.interface.device.destroySampler(self.sampler, null);
        self.interface.device.destroyImageView(self.image_view, null);
        self.vk_allocator.free_image(self.image);

        for(0..self.map_texels_used.len) |i|
        {
            self.interface.allocator.free(self.map_texels_used[i]);
        }
        self.interface.allocator.free(self.map_texels_used);
    }

    pub fn init(interface: *VkInterface, vk_allocator: *VulkanAllocator, width: u32, height: u32) !TextureAtlas2D
    {
        const image = try vk_allocator.alloc_image_2d_empty(width, height, .a8b8g8r8_srgb_pack32, .Texture);

        const image_view = try create_image_view_2d(interface, image.image, .a8b8g8r8_srgb_pack32);
        const sampler = try create_sampler_2d_linear_repeat_no_mipmap(interface);

        const texels_used = try interface.allocator.alloc([]bool, width);
        for(0..texels_used.len) |i|
        {
            texels_used[i] = try interface.allocator.alloc(bool, height);
        }

        for(0..texels_used.len) |i|
        {
            for(0..texels_used[i].len) |j|
            {
                texels_used[i][j] = false;
            }
        }

        return .{
            .interface = interface,
            .vk_allocator = vk_allocator,
            .width = width,
            .height = height,
            .image = image,
            .image_view = image_view,
            .sampler = sampler,
            .map_texels_used = texels_used
        };
    }

    pub fn remove_texture(self: *VkInterface, suballocation: TextureSuballocation) !void
    {
        const f_width = @as(f32, @floatFromInt(self.width));
        const f_height = @as(f32, @floatFromInt(self.height));

        const pix_x: u32 = @intFromFloat(suballocation.pos_x * f_width);
        const pix_y: u32 = @intFromFloat(suballocation.pos_y * f_height);

        const pix_w: u32 = @intFromFloat(suballocation.scl_x * f_width);
        const pix_h: u32 = @intFromFloat(suballocation.scl_y * f_height);
        
        if(pix_x + pix_w > self.width or pix_y + pix_h > self.height) return TextureAtlasError.OutOfRange;

        for(pix_x..pix_x + pix_w) |i| {
        for(pix_y..pix_y + pix_h) |j|
        {
            self.texels_used[i][j] = false;
        }}
    }
};
