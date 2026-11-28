const std = @import("std");
const ash = @import("ashbloom");

const Vec = ash.math.linalg.Vec;

pub const BodyState = struct
{
    /// Position of the body.
    pos: Vec(f32, 2),
    /// Velocity of the body per second.
    vel: Vec(f32, 2),
    /// Acceleration of the body per second squared.
    acc: Vec(f32, 2),
    /// Sum of forces applied to this body in the last tick.
    net_force: Vec(f32, 2)
};

/// Represents a circular particle with a point and mass.
pub const Particle2D = struct
{
    state: BodyState,

    mass: f32,
    radius: f32,

    pub const InitOptions = struct
    {
        pos: Vec(f32, 2),
        vel: ?Vec(f32, 2) = null,
        acc: ?Vec(f32, 2) = null,
        mass: f32
    };

    pub fn add_force(self: *Particle2D, force: Vec(f32, 2)) void
    {
        self.state.net_force.add(force);
    }

    pub fn find_next_position_euler(self: *Particle2D, time: f32) BodyState
    {
        // F = ma
        const new_acc = self.state.net_force.init_div(self.mass);

        const new_vel = self.state.vel.init_add(new_acc);

        const vel_t = new_vel.init_mul(time);
        const new_pos = self.state.pos.init_add(vel_t);

        return .{
            .pos = new_pos,
            .vel = new_vel,
            .acc = new_acc,
            .net_force = .zero
        };
    }

    pub fn init(options: InitOptions) Particle2D
    {
        return .{
            .state = .{
                .pos = options.pos,
                .vel = options.vel orelse .init(.{0, 0}),
                .acc = options.acc orelse .init(.{0, 0}),
                .net_force = .zero,
            },
            .mass = options.mass,
            .radius = 25,
        };
    }
};

/// Represents a generic two-dimensional body (object with a position and mass) that can be simulated via a system.
pub const Body2D = struct
{
    context: *anyopaque,

    /// Position of the body.
    pos: Vec(f32, 2),
    /// Velocity of the body per second.
    vel: Vec(f32, 2)
};

/// Represents a collection of objects that will commonly physically interact with one another.
pub const PhysicalSystem = struct
{
    allocator: *const std.mem.Allocator,

    ticks_per_sec: u32,
    tick_rate: f32,
    timer: f64,

    bodies: std.ArrayList(Particle2D),

    pub fn add_body(self: *PhysicalSystem, body: Particle2D) !void
    {
        try self.bodies.append(self.allocator.*, body);
    }

    pub fn deinit(self: *PhysicalSystem) void
    {
        self.bodies.deinit(self.allocator.*);
    }

    pub fn init(allocator: *const std.mem.Allocator, ticks_per_sec: u32) !PhysicalSystem
    {
        return .{
            .allocator = allocator,
            .ticks_per_sec = ticks_per_sec,
            .tick_rate = 1.0 / @as(f32, @floatFromInt(ticks_per_sec)),
            .timer = 0,
            .bodies = try .initCapacity(allocator.*, 0)
        };
    }

    pub fn tick(self: *PhysicalSystem) void
    {
        for(self.bodies.items) |*b|
        {
            const current_state = b.state;
            const projected_state = b.find_next_position_euler(self.tick_rate);

            const slope_a = (projected_state.pos.data[1] - current_state.pos.data[1]) / (projected_state.pos.data[0] - current_state.pos.data[0]);
            const intercept_a = current_state.pos.data[1] - slope_a * current_state.pos.data[0];

            for(self.bodies.items) |*bb|
            {
                if(b == bb) continue;
                const colliding_state = bb.state;
                const colliding_projected_state = bb.find_next_position_euler(self.tick_rate);

                const slope_b = (colliding_projected_state.pos.data[1] - colliding_state.pos.data[1]) / (colliding_projected_state.pos.data[0] - colliding_state.pos.data[0]);
                const intercept_b = colliding_state.pos.data[1] - slope_b * colliding_state.pos.data[0];

                const hit_distance = b.radius + bb.radius;
                
                const x_hit_1 = (hit_distance - intercept_a + intercept_b) / (slope_a - slope_b);
                const x_hit_2 = (-hit_distance - intercept_a + intercept_b) / (slope_a - slope_b);

                const y_hit_1 = slope_a * hit_distance + intercept_a - (slope_b * hit_distance + intercept_b);
                const y_hit_2 = slope_a * -hit_distance + intercept_a - (slope_b * -hit_distance + intercept_b);

                const x_hit_1_offset = (x_hit_1 - current_state.pos.data[0]) / (projected_state.pos.data[0] - current_state.pos.data[0]);
                const x_hit_2_offset = (x_hit_2 - current_state.pos.data[0]) / (projected_state.pos.data[0] - current_state.pos.data[0]);
                
                const y_hit_1_offset = (y_hit_1 - current_state.pos.data[1]) / (projected_state.pos.data[1] - current_state.pos.data[1]);
                const y_hit_2_offset = (y_hit_2 - current_state.pos.data[1]) / (projected_state.pos.data[1] - current_state.pos.data[1]);

                // if(x_hit_1_offset < 0) x_hit_1_offset = 99999;
                // if(x_hit_2_offset < 0) x_hit_2_offset = 99999;

                // if(y_hit_1_offset < 0) y_hit_1_offset = 99999;
                // if(y_hit_2_offset < 0) y_hit_2_offset = 99999;

                const min_distance = @min(@min(@min(x_hit_1_offset, x_hit_2_offset), y_hit_1_offset), y_hit_2_offset);
                // if(min_distance >= 0 and min_distance <= 1)

                ash.print_stdout("Line A: y = {d}x + {d}\nLine B: y = {d}x + {d}\n", .{slope_a, intercept_a, slope_b, intercept_b});
                ash.print_stdout("X hit points: {d}, {d}\n", .{x_hit_1, x_hit_2});
                ash.print_stdout("Y hit points: {d}, {d}\n", .{y_hit_1, y_hit_2});
                ash.print_stdout("Minimum distance: {d}\n", .{min_distance});
            }

            b.state.pos = projected_state.pos;
            b.state.vel = projected_state.vel;
            b.state.acc = projected_state.acc;
            b.state.net_force = .zero;
        }
    }

    pub fn update(self: *PhysicalSystem, time: f64) void
    {
        self.timer += time;
        while(self.timer >= self.tick_rate)
        {
            self.tick();
            self.timer -= self.tick_rate;
        }
    }
};
