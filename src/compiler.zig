const std = @import("std");
const Instruction = @import("parser.zig").Instruction;

const HEAP_BASE: i32 = 32768;
const CALL_STACK_BASE: i32 = 65536;
const MEMORY_SIZE: i32 = 131072;
const WASM_MAGIC: [4]u8 = .{ 0x00, 0x61, 0x73, 0x6D };
const WASM_VERSION: [4]u8 = .{ 0x01, 0x00, 0x00, 0x00 };

const GLOBAL_SP: u32 = 0;
const LOCAL_TMP_A: u32 = 0;
const LOCAL_TMP_B: u32 = 1;
const LOCAL_IP: u32 = 2;
const LOCAL_CSP: u32 = 3;

const WasmOpcode = enum(u8) {
    UNREACHABLE = 0x00,
    LOOP = 0x03,
    IF = 0x04,
    END = 0x0B,
    BR = 0x0C,
    RETURN = 0x0F,
    CALL = 0x10,
    SELECT = 0x1B,
    @"local.get" = 0x20,
    @"local.set" = 0x21,
    @"global.get" = 0x23,
    @"global.set" = 0x24,
    @"i32.load" = 0x28,
    @"i64.load" = 0x29,
    @"i32.store" = 0x36,
    @"i64.store" = 0x37,
    @"i32.const" = 0x41,
    @"i64.const" = 0x42,
    @"i32.eqz" = 0x45,
    @"i32.eq" = 0x46,
    @"i64.eqz" = 0x50,
    @"i64.ne" = 0x52,
    @"i64.lt_s" = 0x53,
    @"i32.add" = 0x6A,
    @"i32.sub" = 0x6B,
    @"i32.and" = 0x71,
    @"i32.shl" = 0x74,
    @"i64.add" = 0x7C,
    @"i64.sub" = 0x7D,
    @"i64.mul" = 0x7E,
    @"i64.div_s" = 0x7F,
    @"i64.rem_s" = 0x81,
    @"i64.xor" = 0x85,
    @"i32.wrap_i64" = 0xA7,
    @"i64.extend_i32_u" = 0xAD,
    PREFIX_FC = 0xFC
};

const WasmSection = enum(u8) {
    TYPE = 0x01,
    IMPORT = 0x02,
    FUNCTION = 0x03,
    MEMORY = 0x05,
    GLOBAL = 0x06,
    EXPORT = 0x07,
    CODE = 0x0A
};

/// A structure for writing binary WebAssembly data.
const WasmWriter = struct {
    allocator: std.mem.Allocator,
    buffer: *std.ArrayList(u8),

    /// Writes the given byte into the buffer.
    fn writeByte(self: *WasmWriter, byte: u8) !void {
        try self.buffer.append(self.allocator, byte);
    }

    /// Writes the given opcode byte into the buffer.
    fn writeOpcode(self: *WasmWriter, opcode: WasmOpcode) !void {
        try self.writeByte(@intFromEnum(opcode));
    }

    /// Writes an unsigned 32-bit integer using LEB128 encoding.
    fn writeU32Leb128(self: *WasmWriter, value: u32) !void {
        var remaining: u32 = value;

        while (true) {
            var byte: u8 = @truncate(remaining & 0x7F);
            remaining >>= 7;
            if (remaining != 0) byte |= 0x80;
            
            try self.writeByte(byte);
            if (remaining == 0) break;
        }
    }

    /// Writes a signed integer of type `T` using SLEB128 encoding.
    fn writeSleb128(self: *WasmWriter, comptime T: type, value: T) !void {
        var remaining: T = value;

        while (true) {
            var byte: u8 = @truncate(@as(@Int(.unsigned, @bitSizeOf(T)), @bitCast(remaining)) & 0x7F);
            remaining = @divFloor(remaining, 128);

            const done: bool = (remaining == 0 and (byte & 0x40) == 0) or (remaining == -1 and (byte & 0x40) != 0);
            if (!done) byte |= 0x80;

            try self.writeByte(byte);
            if (done) break;
        }
    }

    /// Writes a WebAssembly section with the given identifier, payload length, and contents.
    fn writeSection(self: *WasmWriter, id: WasmSection, bytes: []const u8) !void {
        try self.writeByte(@intFromEnum(id));
        try self.writeU32Leb128(@intCast(bytes.len));

        try self.buffer.appendSlice(self.allocator, bytes);
    }

    /// Emits a memory access instruction with type-dependent alignment and zero offset.
    fn emitMemoryAccess(self: *WasmWriter, comptime T: type, opcode: WasmOpcode) !void {
        try self.writeOpcode(opcode);

        if (T == i32) {
            try self.writeByte(0x02);  // align 4
        } else {
            try self.writeByte(0x03);  // align 8
        }
        try self.writeByte(0x00);  // offset 0
    }

    /// Emits instructions to move the stack pointer by the given amount.
    fn emitMoveStackPointer(self: *WasmWriter, opcode: WasmOpcode, amount: i64) !void {
        try self.writeOpcode(.@"global.get");
        try self.writeU32Leb128(GLOBAL_SP);

        try self.writeOpcode(.@"i32.const");
        try self.writeSleb128(i32, @intCast(amount));

        try self.writeOpcode(opcode);

        try self.writeOpcode(.@"global.set");
        try self.writeU32Leb128(GLOBAL_SP);
    }

    /// Emits instructions to scale an index by shifting it left by the given number of bits.
    fn emitScaleIndex(self: *WasmWriter, shift: i32) !void {
        try self.writeOpcode(.@"i32.const");
        try self.writeSleb128(i32, shift);

        try self.writeOpcode(.@"i32.shl");
    }

    /// Emits instructions to calculate a linear memory address relative to the stack pointer with the given offset.
    fn emitCalculateStackAddress(self: *WasmWriter, offset: i64) !void {
        try self.writeOpcode(.@"global.get");
        try self.writeU32Leb128(GLOBAL_SP);

        try self.writeOpcode(.@"i32.const");
        try self.writeSleb128(i32, @intCast(offset));

        try self.writeOpcode(.@"i32.sub");

        try self.emitScaleIndex(3);
    }

    /// Emits instructions to calculate a linear memory address relative to the heap base address.
    fn emitCalculateHeapAddress(self: *WasmWriter) !void {
        try self.writeOpcode(.@"i32.wrap_i64");

        try self.emitScaleIndex(3);

        try self.writeOpcode(.@"i32.const");
        try self.writeSleb128(i32, HEAP_BASE);

        try self.writeOpcode(.@"i32.add");
    }

    /// Emits instructions to calculate a linear memory address relative to the call stack base address.
    fn emitCalculateCallStackAddress(self: *WasmWriter) !void {
        try self.writeOpcode(.@"local.get");
        try self.writeU32Leb128(LOCAL_CSP);

        try self.emitScaleIndex(2);

        try self.writeOpcode(.@"i32.const");
        try self.writeSleb128(i32, CALL_STACK_BASE);

        try self.writeOpcode(.@"i32.add");
    }

    /// Emits instructions to load an i64 value from the stack at the given offset.
    fn emitLoadFromStack(self: *WasmWriter, offset: i64) !void {
        try self.emitCalculateStackAddress(offset);
        try self.emitMemoryAccess(i64, .@"i64.load");
    }

    /// Emits instructions to perform an arithmetic operation on the top two stack values.
    fn emitArithmetic(self: *WasmWriter, opcode: WasmOpcode) !void {
        try self.emitCalculateStackAddress(2);

        try self.emitLoadFromStack(2);
        try self.emitLoadFromStack(1);

        try self.writeOpcode(opcode);

        try self.emitMemoryAccess(i64, .@"i64.store");
        try self.emitMoveStackPointer(.@"i32.sub", 1);
    }

    /// Emits instructions to perform floored division or modulo on the top two stack values.
    fn emitFlooredDivision(self: *WasmWriter, modulo: bool) !void {
        try self.emitCalculateStackAddress(2);

        try self.emitLoadFromStack(2);

        try self.writeOpcode(.@"local.set");
        try self.writeU32Leb128(LOCAL_TMP_A);

        try self.emitLoadFromStack(1);

        try self.writeOpcode(.@"local.set");
        try self.writeU32Leb128(LOCAL_TMP_B);

        try self.writeOpcode(.@"local.get");
        try self.writeU32Leb128(LOCAL_TMP_A);

        try self.writeOpcode(.@"local.get");
        try self.writeU32Leb128(LOCAL_TMP_B);

        if (modulo) {
            try self.writeOpcode(.@"i64.rem_s");

            try self.writeOpcode(.@"local.get");
            try self.writeU32Leb128(LOCAL_TMP_B);

            try self.writeOpcode(.@"i64.add");
        } else {
            try self.writeOpcode(.@"i64.div_s");

            try self.writeOpcode(.@"i64.const");
            try self.writeSleb128(i64, 1);

            try self.writeOpcode(.@"i64.sub");
        }
        try self.writeOpcode(.@"local.get");
        try self.writeU32Leb128(LOCAL_TMP_A);

        try self.writeOpcode(.@"local.get");
        try self.writeU32Leb128(LOCAL_TMP_B);

        try self.writeOpcode(if (modulo) .@"i64.rem_s" else .@"i64.div_s");

        try self.writeOpcode(.@"local.get");
        try self.writeU32Leb128(LOCAL_TMP_A);

        try self.writeOpcode(.@"local.get");
        try self.writeU32Leb128(LOCAL_TMP_B);

        try self.writeOpcode(.@"i64.rem_s");

        try self.writeOpcode(.@"i64.const");
        try self.writeSleb128(i64, 0);

        try self.writeOpcode(.@"i64.ne");

        try self.writeOpcode(.@"local.get");
        try self.writeU32Leb128(LOCAL_TMP_A);

        try self.writeOpcode(.@"local.get");
        try self.writeU32Leb128(LOCAL_TMP_B);

        try self.writeOpcode(.@"i64.xor");

        try self.writeOpcode(.@"i64.const");
        try self.writeSleb128(i64, 0);

        try self.writeOpcode(.@"i64.lt_s");

        try self.writeOpcode(.@"i32.and");
        try self.writeOpcode(.SELECT);

        try self.emitMemoryAccess(i64, .@"i64.store");
        try self.emitMoveStackPointer(.@"i32.sub", 1);
    }

    /// Initializes and returns a `WasmWriter` instance.
    pub fn init(allocator: std.mem.Allocator, buffer: *std.ArrayList(u8)) WasmWriter {
        return WasmWriter{ .allocator = allocator, .buffer = buffer };
    } 
};

/// A structure for compiling instructions into WebAssembly.
pub const Compiler = struct {
    allocator: std.mem.Allocator,
    instructions: []const Instruction,
    labels: std.StringHashMap(usize),

    /// Initializes and returns a `Compiler` instance.
    pub fn init(allocator: std.mem.Allocator, instructions: []const Instruction) !Compiler {
        var labels: std.StringHashMap(usize) = .init(allocator);
        errdefer labels.deinit();

        for (instructions, 0..) |instruction, i| {
            switch (instruction) {
                .LABEL => |label| _ = try labels.getOrPutValue(label, i),
                else => {}
            }
        }
        return Compiler{ .allocator = allocator, .instructions = instructions, .labels = labels };
    }

    /// Deinitializes the `Compiler` instance and frees all allocated memory.
    pub fn deinit(self: *Compiler) void {
        self.labels.deinit();
    }

    /// Compiles the instruction stream of the `Compiler` instance into a WebAssembly module.
    pub fn compile(self: *Compiler) ![]u8 {
        var run_buffer: std.ArrayList(u8) = .empty;
        defer run_buffer.deinit(self.allocator);

        var run_writer: WasmWriter = .init(self.allocator, &run_buffer);

        // Locals
        const locals: [5]u8 = .{
            0x02,  // 2 local groups
            0x02, 0x7E,  // 2 locals: i64
            0x02, 0x7F  // 2 locals: i32
        };
        try run_buffer.appendSlice(self.allocator, &locals);

        try run_writer.writeOpcode(.@"i32.const");
        try run_writer.writeSleb128(i32, 0);

        try run_writer.writeOpcode(.@"local.set");
        try run_writer.writeU32Leb128(LOCAL_IP);

        try run_writer.writeOpcode(.@"i32.const");
        try run_writer.writeSleb128(i32, 0);

        try run_writer.writeOpcode(.@"local.set");
        try run_writer.writeU32Leb128(LOCAL_CSP);

        try run_writer.writeOpcode(.LOOP);
        try run_writer.writeByte(0x40);  // no result

        for (self.instructions, 0..) |instruction, i| {
            try run_writer.writeOpcode(.@"local.get");
            try run_writer.writeU32Leb128(LOCAL_IP);

            try run_writer.writeOpcode(.@"i32.const");
            try run_writer.writeSleb128(i32, @intCast(i));

            try run_writer.writeOpcode(.@"i32.eq");

            try run_writer.writeOpcode(.IF);
            try run_writer.writeByte(0x40);  // no result

            try run_writer.writeOpcode(.@"i32.const");
            try run_writer.writeSleb128(i32, @intCast(i + 1));

            try run_writer.writeOpcode(.@"local.set");
            try run_writer.writeU32Leb128(LOCAL_IP);

            var terminate: bool = false;

            switch (instruction) {
                .PUSH => |v| {
                    try run_writer.emitCalculateStackAddress(0);

                    try run_writer.writeOpcode(.@"i64.const");
                    try run_writer.writeSleb128(i64, try v.toInt(i64));

                    try run_writer.emitMemoryAccess(i64, .@"i64.store");
                    try run_writer.emitMoveStackPointer(.@"i32.add", 1);
                },
                .DUP => {
                    try run_writer.emitCalculateStackAddress(0);
                    try run_writer.emitLoadFromStack(1);
                    try run_writer.emitMemoryAccess(i64, .@"i64.store");
                    try run_writer.emitMoveStackPointer(.@"i32.add", 1);
                },
                .SWAP => {
                    try run_writer.emitLoadFromStack(1);

                    try run_writer.writeOpcode(.@"local.set");
                    try run_writer.writeU32Leb128(LOCAL_TMP_A);

                    try run_writer.emitLoadFromStack(2);

                    try run_writer.writeOpcode(.@"local.set");
                    try run_writer.writeU32Leb128(LOCAL_TMP_B);

                    try run_writer.emitCalculateStackAddress(2);

                    try run_writer.writeOpcode(.@"local.get");
                    try run_writer.writeU32Leb128(LOCAL_TMP_A);

                    try run_writer.emitMemoryAccess(i64, .@"i64.store");
                    try run_writer.emitCalculateStackAddress(1);

                    try run_writer.writeOpcode(.@"local.get");
                    try run_writer.writeU32Leb128(LOCAL_TMP_B);

                    try run_writer.emitMemoryAccess(i64, .@"i64.store");
                },
                .DROP => try run_writer.emitMoveStackPointer(.@"i32.sub", 1),
                .COPY => |v| {
                    if (v < 0) return error.StackError;

                    try run_writer.emitCalculateStackAddress(0);
                    try run_writer.emitLoadFromStack(v + 1);
                    try run_writer.emitMemoryAccess(i64, .@"i64.store");
                    try run_writer.emitMoveStackPointer(.@"i32.add", 1);
                },
                .SLIDE => |v| {
                    if (v < 0) return error.StackError;

                    try run_writer.emitCalculateStackAddress(v + 1);
                    try run_writer.emitLoadFromStack(1);
                    try run_writer.emitMemoryAccess(i64, .@"i64.store");
                    try run_writer.emitMoveStackPointer(.@"i32.sub", v);
                },
                .ADD => try run_writer.emitArithmetic(.@"i64.add"),
                .SUB => try run_writer.emitArithmetic(.@"i64.sub"),
                .MUL => try run_writer.emitArithmetic(.@"i64.mul"),
                .DIV => try run_writer.emitFlooredDivision(false),
                .MOD => try run_writer.emitFlooredDivision(true),
                .READC => {
                    try run_writer.emitLoadFromStack(1);
                    try run_writer.emitCalculateHeapAddress();

                    try run_writer.writeOpcode(.CALL);
                    try run_writer.writeU32Leb128(0);

                    try run_writer.writeOpcode(.@"i64.extend_i32_u");

                    try run_writer.emitMemoryAccess(i64, .@"i64.store");
                    try run_writer.emitMoveStackPointer(.@"i32.sub", 1);
                },
                .READI => {
                    try run_writer.emitLoadFromStack(1);
                    try run_writer.emitCalculateHeapAddress();

                    try run_writer.writeOpcode(.CALL);
                    try run_writer.writeU32Leb128(1);

                    try run_writer.emitMemoryAccess(i64, .@"i64.store");
                    try run_writer.emitMoveStackPointer(.@"i32.sub", 1);
                },
                .PRINTC => {
                    try run_writer.emitLoadFromStack(1);

                    try run_writer.writeOpcode(.@"i32.wrap_i64");

                    try run_writer.writeOpcode(.CALL);
                    try run_writer.writeU32Leb128(2);

                    try run_writer.emitMoveStackPointer(.@"i32.sub", 1);
                },
                .PRINTI => {
                    try run_writer.emitLoadFromStack(1);

                    try run_writer.writeOpcode(.CALL);
                    try run_writer.writeU32Leb128(3);

                    try run_writer.emitMoveStackPointer(.@"i32.sub", 1);
                },
                .STORE => {
                    try run_writer.emitLoadFromStack(2);
                    try run_writer.emitCalculateHeapAddress();
                    try run_writer.emitLoadFromStack(1);

                    try run_writer.emitMemoryAccess(i64, .@"i64.store");
                    try run_writer.emitMoveStackPointer(.@"i32.sub", 2);
                },
                .RETRIEVE => {
                    try run_writer.emitCalculateStackAddress(1);
                    try run_writer.emitLoadFromStack(1);
                    try run_writer.emitCalculateHeapAddress();

                    try run_writer.emitMemoryAccess(i64, .@"i64.load");
                    try run_writer.emitMemoryAccess(i64, .@"i64.store");
                },
                .LABEL => {},  // No runtime op
                .CALL => |v| {
                    const target: usize = self.labels.get(v) orelse return error.LabelError;

                    try run_writer.emitCalculateCallStackAddress();

                    try run_writer.writeOpcode(.@"i32.const");
                    try run_writer.writeSleb128(i32, @intCast(i + 1));

                    try run_writer.emitMemoryAccess(i32, .@"i32.store");

                    try run_writer.writeOpcode(.@"local.get");
                    try run_writer.writeU32Leb128(LOCAL_CSP);

                    try run_writer.writeOpcode(.@"i32.const");
                    try run_writer.writeSleb128(i32, 1);

                    try run_writer.writeOpcode(.@"i32.add");

                    try run_writer.writeOpcode(.@"local.set");
                    try run_writer.writeU32Leb128(LOCAL_CSP);

                    try run_writer.writeOpcode(.@"i32.const");
                    try run_writer.writeSleb128(i32, @intCast(target));

                    try run_writer.writeOpcode(.@"local.set");
                    try run_writer.writeU32Leb128(LOCAL_IP);
                },
                .JMP => |v| {
                    const target: usize = self.labels.get(v) orelse return error.LabelError;

                    try run_writer.writeOpcode(.@"i32.const");
                    try run_writer.writeSleb128(i32, @intCast(target));

                    try run_writer.writeOpcode(.@"local.set");
                    try run_writer.writeU32Leb128(LOCAL_IP);
                },
                .JZ => |v| {
                    const target: usize = self.labels.get(v) orelse return error.LabelError;

                    try run_writer.emitLoadFromStack(1);
                    
                    try run_writer.writeOpcode(.@"i64.eqz");

                    try run_writer.emitMoveStackPointer(.@"i32.sub", 1);

                    try run_writer.writeOpcode(.IF);
                    try run_writer.writeByte(0x40);  // no result

                    try run_writer.writeOpcode(.@"i32.const");
                    try run_writer.writeSleb128(i32, @intCast(target));

                    try run_writer.writeOpcode(.@"local.set");
                    try run_writer.writeU32Leb128(LOCAL_IP);

                    try run_writer.writeOpcode(.END);
                },
                .JN => |v| {
                    const target: usize = self.labels.get(v) orelse return error.LabelError;

                    try run_writer.emitLoadFromStack(1);

                    try run_writer.writeOpcode(.@"i64.const");
                    try run_writer.writeSleb128(i64, 0);
                    
                    try run_writer.writeOpcode(.@"i64.lt_s");

                    try run_writer.emitMoveStackPointer(.@"i32.sub", 1);

                    try run_writer.writeOpcode(.IF);
                    try run_writer.writeByte(0x40);  // no result

                    try run_writer.writeOpcode(.@"i32.const");
                    try run_writer.writeSleb128(i32, @intCast(target));

                    try run_writer.writeOpcode(.@"local.set");
                    try run_writer.writeU32Leb128(LOCAL_IP);

                    try run_writer.writeOpcode(.END);
                },
                .RET => {
                    try run_writer.writeOpcode(.@"local.get");
                    try run_writer.writeU32Leb128(LOCAL_CSP);

                    try run_writer.writeOpcode(.@"i32.eqz");

                    try run_writer.writeOpcode(.IF);
                    try run_writer.writeByte(0x40);  // no result
                    try run_writer.writeOpcode(.UNREACHABLE);
                    try run_writer.writeOpcode(.END);

                    try run_writer.writeOpcode(.@"local.get");
                    try run_writer.writeU32Leb128(LOCAL_CSP);

                    try run_writer.writeOpcode(.@"i32.const");
                    try run_writer.writeSleb128(i32, 1);

                    try run_writer.writeOpcode(.@"i32.sub");

                    try run_writer.writeOpcode(.@"local.set");
                    try run_writer.writeU32Leb128(LOCAL_CSP);

                    try run_writer.emitCalculateCallStackAddress();
                    try run_writer.emitMemoryAccess(i32, .@"i32.load");

                    try run_writer.writeOpcode(.@"local.set");
                    try run_writer.writeU32Leb128(LOCAL_IP);
                },
                .END => terminate = true
            }

            if (terminate) {
                try run_writer.writeOpcode(.RETURN);
            } else {
                try run_writer.writeOpcode(.BR);
                try run_writer.writeU32Leb128(1);
            }
            try run_writer.writeOpcode(.END);
        }
        try run_writer.writeOpcode(.RETURN);
        try run_writer.writeOpcode(.END);
        try run_writer.writeOpcode(.END);

        var reset_buffer: std.ArrayList(u8) = .empty;
        defer reset_buffer.deinit(self.allocator);

        var reset_writer: WasmWriter = .init(self.allocator, &reset_buffer);

        try reset_writer.writeByte(0x00);  // No local groups

        try reset_writer.writeOpcode(.@"i32.const");
        try reset_writer.writeSleb128(i32, 0);

        try reset_writer.writeOpcode(.@"i32.const");
        try reset_writer.writeSleb128(i32, 0);

        try reset_writer.writeOpcode(.@"i32.const");
        try reset_writer.writeSleb128(i32, MEMORY_SIZE);

        try reset_writer.writeOpcode(.PREFIX_FC);
        try reset_writer.writeU32Leb128(11);  // memory.fill
        try reset_writer.writeU32Leb128(0);

        try reset_writer.writeOpcode(.@"i32.const");
        try reset_writer.writeSleb128(i32, 0);

        try reset_writer.writeOpcode(.@"global.set");
        try reset_writer.writeU32Leb128(GLOBAL_SP);

        try reset_writer.writeOpcode(.END);

        var output_buffer: std.ArrayList(u8) = .empty;
        defer output_buffer.deinit(self.allocator);

        var output_writer: WasmWriter = .init(self.allocator, &output_buffer);

        // Wasm magic and version
        try output_buffer.appendSlice(self.allocator, &WASM_MAGIC);
        try output_buffer.appendSlice(self.allocator, &WASM_VERSION);

        // Types
        const type_section: [20]u8 = .{
            0x05,  // 5 types
            0x60, 0x00, 0x00,  // Type 0: () -> ()
            0x60, 0x00, 0x01, 0x7F,  // Type 1: () -> i32
            0x60, 0x00, 0x01, 0x7E,  // Type 2: () -> i64
            0x60, 0x01, 0x7F, 0x00,  // Type 3: (i32) -> ()
            0x60, 0x01, 0x7E, 0x00   // Type 4: (i64) -> ()
        };
        try output_writer.writeSection(.TYPE, &type_section);

        // Imports
        var import_buffer: std.ArrayList(u8) = .empty;
        defer import_buffer.deinit(self.allocator);

        var import_writer: WasmWriter = .init(self.allocator, &import_buffer);

        try import_writer.writeByte(0x04);  // 4 imports

        // env.readc
        try import_writer.writeByte(0x03);
        try import_buffer.appendSlice(self.allocator, "env");

        try import_writer.writeByte(0x05);
        try import_buffer.appendSlice(self.allocator, "readc");

        try import_writer.writeByte(0x00);  // Function import
        try import_writer.writeByte(0x01);  // Type 1

        // env.readi
        try import_writer.writeByte(0x03);
        try import_buffer.appendSlice(self.allocator, "env");

        try import_writer.writeByte(0x05);
        try import_buffer.appendSlice(self.allocator, "readi");

        try import_writer.writeByte(0x00);  // Function import
        try import_writer.writeByte(0x02);  // Type 2

        // env.printc
        try import_writer.writeByte(0x03);
        try import_buffer.appendSlice(self.allocator, "env");

        try import_writer.writeByte(0x06);
        try import_buffer.appendSlice(self.allocator, "printc");

        try import_writer.writeByte(0x00);  // Function import
        try import_writer.writeByte(0x03);  // Type 3

        // env.printi
        try import_writer.writeByte(0x03);
        try import_buffer.appendSlice(self.allocator, "env");

        try import_writer.writeByte(0x06);
        try import_buffer.appendSlice(self.allocator, "printi");

        try import_writer.writeByte(0x00);  // Function import
        try import_writer.writeByte(0x04);  // Type 4

        try output_writer.writeSection(.IMPORT, import_buffer.items);

        // Functions
        const function_section: [3]u8 = .{
            0x02,  // 2 functions
            0x00,  // Type 0
            0x00  // Type 0
        };
        try output_writer.writeSection(.FUNCTION, &function_section);

        // Memories
        const memory_section: [3]u8 = .{
            0x01,  // 1 memory
            0x00,  // Minimum only
            0x02  // 2 pages
        };
        try output_writer.writeSection(.MEMORY, &memory_section);

        // Globals
        const global_section: [6]u8 = .{
            0x01,  // 1 global
            0x7F,  // i32
            0x01,  // Mutable
            0x41, 0x00,  // i32.const 0
            0x0B  // end
        };
        try output_writer.writeSection(.GLOBAL, &global_section);

        // Exports
        const export_section: [26]u8 = .{
            0x04,  // 4 exports

            0x03, 'r', 'u', 'n',
            0x00, 0x04,  // Function 4

            0x05, 'r', 'e', 's', 'e', 't',
            0x00, 0x05,  // Function 5

            0x03, 'm', 'e', 'm',
            0x02, 0x00,  // Memory 0

            0x02, 's', 'p',
            0x03, 0x00  // Global 0
        };
        try output_writer.writeSection(.EXPORT, &export_section);

        var code_buffer: std.ArrayList(u8) = .empty;
        defer code_buffer.deinit(self.allocator);

        var code_writer: WasmWriter = .init(self.allocator, &code_buffer);

        // Code
        try code_writer.writeByte(0x02);  // 2 function bodies

        // run
        try code_writer.writeU32Leb128(@intCast(run_buffer.items.len));
        try code_buffer.appendSlice(self.allocator, run_buffer.items);

        // reset
        try code_writer.writeU32Leb128(@intCast(reset_buffer.items.len));
        try code_buffer.appendSlice(self.allocator, reset_buffer.items);

        try output_writer.writeSection(.CODE, code_buffer.items);

        return try output_buffer.toOwnedSlice(self.allocator);
    }
};
