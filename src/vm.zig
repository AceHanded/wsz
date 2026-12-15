const std = @import("std");
const Instruction = @import("parser.zig").Instruction;
const BigInt = std.math.big.int.Managed;

/// A structure for executing instructions.
pub const Vm = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    instructions: []const Instruction,
    ip: usize,
    stack: std.ArrayList(BigInt),
    heap: std.AutoHashMap(isize, BigInt),
    call_stack: std.ArrayList(usize),
    labels: std.StringHashMap(usize),

    /// Parses the given string as a base-10 signed integer of type `std.math.big.int.Managed`.
    fn parseBigInt(self: *Vm, buf: []const u8) !BigInt {
        if (buf.len == 0) return error.InvalidCharacter;

        var value: BigInt = try BigInt.init(self.allocator);
        errdefer value.deinit();

        var digits: []const u8 = buf;
        var negative: bool = false;

        if (digits[0] == '-') {
            negative = true;
            digits = digits[1..];
        } else if (digits[0] == '+') {
            digits = digits[1..];
        }
        if (digits.len == 0) return error.InvalidCharacter;

        try value.setString(10, digits);
        if (negative and !value.eqlZero()) value.negate();

        return value;
    }

    /// Initializes and returns a `Vm` instance.
    pub fn init(allocator: std.mem.Allocator, io: std.Io, instructions: []const Instruction) !Vm {
        var stack: std.ArrayList(BigInt) = .empty;
        errdefer stack.deinit(allocator);

        var heap: std.AutoHashMap(isize, BigInt) = .init(allocator);
        errdefer heap.deinit();

        var call_stack: std.ArrayList(usize) = .empty;
        errdefer call_stack.deinit(allocator);

        var labels: std.StringHashMap(usize) = .init(allocator);
        errdefer labels.deinit();

        for (instructions, 0..) |instruction, i| {
            switch (instruction) {
                .LABEL => |label| _ = try labels.getOrPutValue(label, i),
                else => {}
            }
        }
        return Vm{ .allocator = allocator, .io = io, .instructions = instructions, .ip = 0, .stack = stack, .heap = heap, .call_stack = call_stack, .labels = labels };
    }

    /// Deinitializes the `Vm` instance and frees all allocated memory.
    pub fn deinit(self: *Vm) void {
        for (self.stack.items) |*value| value.deinit();
        self.stack.deinit(self.allocator);

        var iterator = self.heap.valueIterator();
        while (iterator.next()) |value| value.deinit();
        self.heap.deinit();

        self.call_stack.deinit(self.allocator);
        self.labels.deinit();
    }

    /// Resets the state of the `Vm` instance and retains all allocated memory.
    pub fn reset(self: *Vm) void {
        for (self.stack.items) |*value| value.deinit();
        self.stack.clearRetainingCapacity();

        var iterator = self.heap.valueIterator();
        while (iterator.next()) |value| value.deinit();
        self.heap.clearRetainingCapacity();
    }

    /// Executes the instruction stream of the `Vm` instance.
    pub fn run(self: *Vm) !void {
        while (self.ip < self.instructions.len) : (self.ip += 1) {
            const instruction: Instruction = self.instructions[self.ip];

            switch (instruction) {
                .PUSH => |v| {
                    var copy: BigInt = try v.clone();
                    errdefer copy.deinit();

                    try self.stack.append(self.allocator, copy);
                },
                .DUP => {
                    const len: usize = self.stack.items.len;
                    if (len == 0) return error.StackError;

                    const value: BigInt = self.stack.items[len - 1];

                    var copy: BigInt = try value.clone();
                    errdefer copy.deinit();

                    try self.stack.append(self.allocator, copy);
                },
                .SWAP => {
                    const len: usize = self.stack.items.len;
                    if (len < 2) return error.StackError;

                    std.mem.swap(BigInt, &self.stack.items[len - 1], &self.stack.items[len - 2]);
                },
                .DROP => {
                    if (self.stack.items.len == 0) return error.StackError;

                    var value: BigInt = self.stack.pop().?;
                    value.deinit();
                },
                .COPY => |v| {
                    if (v < 0) return error.StackError;

                    const len: usize = self.stack.items.len;
                    const right_idx: usize = @as(usize, @intCast(v));
                    if (right_idx >= len) return error.StackError;

                    const value: BigInt = self.stack.items[len - 1 - right_idx];

                    var copy: BigInt = try value.clone();
                    errdefer copy.deinit();

                    try self.stack.append(self.allocator, copy);
                },
                .SLIDE => |v| {
                    if (v < 0) {
                        return error.StackError;
                    } else if (v == 0) {
                        continue;
                    }
                    const n: usize = @intCast(v);
                    const len: usize = self.stack.items.len;
                    if (len == 0 or n >= len) return error.StackError;

                    const start: usize = len - n - 1;
                    for (self.stack.items[start..len - 1]) |*value| value.deinit();

                    const top: BigInt = self.stack.items[len - 1];
                    self.stack.items[start] = top;
                    self.stack.items.len -= n;
                },
                .ADD => {
                    if (self.stack.items.len < 2) return error.StackError;

                    var right: BigInt = self.stack.pop().?;
                    defer right.deinit();

                    var left: BigInt = self.stack.pop().?;
                    defer left.deinit();

                    var result: BigInt = try BigInt.init(self.allocator);
                    errdefer result.deinit();

                    try result.add(&left, &right);
                    try self.stack.append(self.allocator, result);
                },
                .SUB => {
                    if (self.stack.items.len < 2) return error.StackError;

                    var right: BigInt = self.stack.pop().?;
                    defer right.deinit();

                    var left: BigInt = self.stack.pop().?;
                    defer left.deinit();

                    var result: BigInt = try BigInt.init(self.allocator);
                    errdefer result.deinit();

                    try result.sub(&left, &right);
                    try self.stack.append(self.allocator, result);
                },
                .MUL => {
                    if (self.stack.items.len < 2) return error.StackError;

                    var right: BigInt = self.stack.pop().?;
                    defer right.deinit();

                    var left: BigInt = self.stack.pop().?;
                    defer left.deinit();

                    var result: BigInt = try BigInt.init(self.allocator);
                    errdefer result.deinit();

                    try result.mul(&left, &right);
                    try self.stack.append(self.allocator, result);
                },
                .DIV => {
                    if (self.stack.items.len < 2) return error.StackError;

                    var remainder: BigInt = try BigInt.init(self.allocator);
                    defer remainder.deinit();

                    var right: BigInt = self.stack.pop().?;
                    defer right.deinit();

                    if (right.eqlZero()) return error.DivisionByZero;

                    var left: BigInt = self.stack.pop().?;
                    defer left.deinit();

                    var result: BigInt = try BigInt.init(self.allocator);
                    errdefer result.deinit();

                    try result.divFloor(&remainder, &left, &right);
                    try self.stack.append(self.allocator, result);
                },
                .MOD => {
                    if (self.stack.items.len < 2) return error.StackError;

                    var quotient: BigInt = try BigInt.init(self.allocator);
                    defer quotient.deinit();

                    var right: BigInt = self.stack.pop().?;
                    defer right.deinit();

                    if (right.eqlZero()) return error.DivisionByZero;

                    var left: BigInt = self.stack.pop().?;
                    defer left.deinit();

                    var result: BigInt = try BigInt.init(self.allocator);
                    errdefer result.deinit();

                    try quotient.divFloor(&result, &left, &right);
                    try self.stack.append(self.allocator, result);
                },
                .READC => {
                    if (self.stack.items.len == 0) return error.StackError;

                    var address: BigInt = self.stack.pop().?;
                    defer address.deinit();

                    var buffer: [1]u8 = undefined;
                    var stdin_reader: std.Io.File.Reader = std.Io.File.stdin().reader(self.io, &buffer);
                    const reader: *std.Io.Reader = &stdin_reader.interface;

                    const value: u8 = reader.takeByte() catch |err| switch (err) {
                        error.ReadFailed => return,
                        error.EndOfStream => return err
                    };
                    var new_value: BigInt = try BigInt.initSet(self.allocator, value);
                    errdefer new_value.deinit();

                    const entry = try self.heap.getOrPut(try address.toInt(isize));
                    if (entry.found_existing) entry.value_ptr.deinit();

                    entry.value_ptr.* = new_value;
                },
                .READI => {
                    if (self.stack.items.len == 0) return error.StackError;

                    var address: BigInt = self.stack.pop().?;
                    defer address.deinit();

                    var buffer: [64]u8 = undefined;
                    var stdin_reader: std.Io.File.Reader = std.Io.File.stdin().reader(self.io, &buffer);
                    const reader: *std.Io.Reader = &stdin_reader.interface;

                    var line: std.ArrayList(u8) = .empty;
                    defer line.deinit(self.allocator);

                    while (true) {
                        const byte: u8 = reader.takeByte() catch |err| switch (err) {
                            error.ReadFailed => return,
                            error.EndOfStream => return err
                        };
                        if (byte == '\n') break;

                        try line.append(self.allocator, byte);
                    }
                    const slice: []const u8 = std.mem.trim(u8, line.items, " \r\t");

                    var value: BigInt = try self.parseBigInt(slice);
                    errdefer value.deinit();

                    const entry = try self.heap.getOrPut(try address.toInt(isize));
                    if (entry.found_existing) entry.value_ptr.deinit();

                    entry.value_ptr.* = value;
                },
                .PRINTC => {
                    if (self.stack.items.len == 0) return error.StackError;

                    var value: BigInt = self.stack.pop().?;
                    defer value.deinit();

                    var buffer: [1]u8 = undefined;
                    var stdout_writer: std.Io.File.Writer = std.Io.File.stdout().writer(self.io, &buffer);
                    const writer: *std.Io.Writer = &stdout_writer.interface;

                    try writer.print("{c}", .{ @as(u8, @intCast(try value.toInt(u8) & 0xff)) });  // Mask value to 8 bits
                    try writer.flush();
                },
                .PRINTI => {
                    if (self.stack.items.len == 0) return error.StackError;

                    var value: BigInt = self.stack.pop().?;
                    defer value.deinit();

                    const decimal: []u8 = try value.toString(self.allocator, 10, .lower);
                    defer self.allocator.free(decimal);

                    var buffer: [64]u8 = undefined;
                    var stdout_writer: std.Io.File.Writer = std.Io.File.stdout().writer(self.io, &buffer);
                    const writer: *std.Io.Writer = &stdout_writer.interface;

                    try writer.writeAll(decimal);
                    try writer.flush();
                },
                .STORE => {
                    if (self.stack.items.len < 2) return error.StackError;

                    var value: BigInt = self.stack.pop().?;
                    errdefer value.deinit();

                    var address: BigInt = self.stack.pop().?;
                    defer address.deinit();

                    const entry = try self.heap.getOrPut(try address.toInt(isize));
                    if (entry.found_existing) entry.value_ptr.deinit();

                    entry.value_ptr.* = value;
                },
                .RETRIEVE => {
                    if (self.stack.items.len == 0) return error.StackError;

                    var address: BigInt = self.stack.pop().?;
                    defer address.deinit();

                    if (self.heap.get(try address.toInt(isize))) |value| {
                        var copy: BigInt = try value.clone();
                        errdefer copy.deinit();

                        try self.stack.append(self.allocator, copy);
                    } else {
                        var zero: BigInt = try BigInt.initSet(self.allocator, 0);
                        errdefer zero.deinit();

                        try self.stack.append(self.allocator, zero);
                    }
                },
                .LABEL => {},  // No runtime op
                .CALL => |v| {
                    const target: usize = self.labels.get(v) orelse return error.LabelError;

                    try self.call_stack.append(self.allocator, self.ip);
                    self.ip = target;
                    continue;
                },
                .JMP => |v| {
                    const target: usize = self.labels.get(v) orelse return error.LabelError;

                    self.ip = target;
                    continue;
                },
                .JZ => |v| {
                    if (self.stack.items.len == 0) return error.StackError;

                    var value: BigInt = self.stack.pop().?;
                    defer value.deinit();

                    if (value.eqlZero()) {
                        const target: usize = self.labels.get(v) orelse return error.LabelError;

                        self.ip = target;
                        continue;
                    }
                },
                .JN => |v| {
                    if (self.stack.items.len == 0) return error.StackError;

                    var value: BigInt = self.stack.pop().?;
                    defer value.deinit();

                    if (value.isPositive() == false and !value.eqlZero()) {
                        const target: usize = self.labels.get(v) orelse return error.LabelError;
                        self.ip = target;
                        continue;
                    }
                },
                .RET => {
                    if (self.call_stack.items.len == 0) return error.CallStackError;

                    self.ip = self.call_stack.pop().?;
                    continue;
                },
                .END => break
            }
        }
        self.ip = 0;
        self.call_stack.clearRetainingCapacity();
    }
};
