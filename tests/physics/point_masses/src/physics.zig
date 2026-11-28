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

    fn find_next_position_euler(self: *Particle2D, time: f32) BodyState
    {
        // F = ma
        var new_acc = self.state.net_force;
        new_acc.div(self.mass);

        const acc_t = new_acc;
        var new_vel = self.state.vel;
        new_vel.add(acc_t);

        var vel_t = new_vel;
        vel_t.mul(time);
        var new_pos = self.state.pos;
        new_pos.add(vel_t);

        return .{
            .pos = new_pos,
            .vel = new_vel,
            .acc = new_acc,
            .net_force = .init(.{0, 0})
        };
    }

    pub fn init(options: InitOptions) Particle2D
    {
        return .{
            .state = .{
                .pos = options.pos,
                .vel = options.vel orelse .init(.{0, 0}),
                .acc = options.acc orelse .init(.{0, 0}),
                .net_force = .init(.{0, 0}),
            },
            .mass = options.mass
        };
    }

    pub fn tick(self: *Particle2D, time: f32) void
    {
        const projected_state = self.find_next_position_euler(time);
        self.state.pos = projected_state.pos;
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
            b.tick(self.tick_rate);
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
