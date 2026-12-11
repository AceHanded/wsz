const std = @import("std");
const Instruction = @import("parser.zig").Instruction;

const HEAP_BASE: i32 = 32768;
const CALL_STACK_BASE: i32 = 65536;
const WASM_MAGIC: [4]u8 = .{ 0x00, 0x61, 0x73, 0x6d };
const WASM_VERSION: [4]u8 = .{ 0x01, 0x00, 0x00, 0x00 };

/// A structure for writing binary WebAssembly data.
const WasmWriter = struct {
    allocator: std.mem.Allocator,
    buffer: *std.ArrayList(u8),

    /// Writes the given byte into the buffer.
    fn writeByte(self: *WasmWriter, byte: u8) !void {
        try self.buffer.append(self.allocator, byte);
    }

    /// Writes an unsigned 32-bit integer using the LEB128 encoding.
    fn writeU32Leb128(self: *WasmWriter, value: u32) !void {
        var remaining: u32 = value;

        while (true) {
            var byte: u8 = @truncate(remaining & 0x7f);
            remaining >>= 7;
            if (remaining != 0) byte |= 0x80;
            
            try self.writeByte(byte);
            if (remaining == 0) break;
        }
    }

    /// Writes a signed integer of type `T` using the SLEB128 encoding.
    fn writeSleb128(self: *WasmWriter, comptime T: type, value: T) !void {
        var remaining: T = value;

        while (true) {
            var byte: u8 = @truncate(@as(@Int(.unsigned, @bitSizeOf(T)), @bitCast(remaining)) & 0x7f);
            remaining = @divFloor(remaining, 128);

            const done: bool = (remaining == 0 and (byte & 0x40) == 0) or (remaining == -1 and (byte & 0x40) != 0);
            if (!done) byte |= 0x80;

            try self.writeByte(byte);
            if (done) break;
        }
    }

    /// Writes an i64 memory access instruction with 8-byte alignment and zero offset.
    fn handleI64(self: *WasmWriter, opcode: u8) !void {
        try self.writeByte(opcode);
        try self.writeByte(0x03);  // align 8
        try self.writeByte(0x00);  // offset 0
    }

    /// Writes a WebAssembly section with the given identifier, payload length, and contents.
    fn writeSection(self: *WasmWriter, id: u8, bytes: []const u8) !void {
        try self.writeByte(id);
        try self.writeU32Leb128(@intCast(bytes.len));

        for (bytes) |byte| {
            try self.writeByte(byte);
        }
    }

    /// Moves the stack pointer by the given amount.
    fn moveSp(self: *WasmWriter, opcode: u8, amount: i64) !void {
        try self.writeByte(0x23);  // global.get
        try self.writeU32Leb128(0);  // sp

        try self.writeByte(0x41);  // i32.const
        try self.writeSleb128(i32, @intCast(amount));

        try self.writeByte(opcode);

        try self.writeByte(0x24);  // global.set
        try self.writeU32Leb128(0);  // sp
    }

    /// Scales an index by shifting it left by the given number of bits.
    fn scaleIndex(self: *WasmWriter, shift: i32) !void {
        try self.writeByte(0x41);  // i32.const
        try self.writeSleb128(i32, shift);

        try self.writeByte(0x74);  // i32.shl
    }

    /// Calculates a linear memory address relative to the stack pointer with the given offset.
    fn calculateAddress(self: *WasmWriter, offset: i64) !void {
        try self.writeByte(0x23);  // global.get
        try self.writeU32Leb128(0);  // sp

        try self.writeByte(0x41);  // i32.const
        try self.writeSleb128(i32, @intCast(offset));

        try self.writeByte(0x6b);  // i32.sub

        try self.scaleIndex(3);
    }

    /// Calculates a linear memory address relative to the heap base address.
    fn calculateHeapAddress(self: *WasmWriter) !void {
        try self.writeByte(0xa7);  // i32.wrap_i64

        try self.scaleIndex(3);

        try self.writeByte(0x41);  // i32.const
        try self.writeSleb128(i32, HEAP_BASE);

        try self.writeByte(0x6a);  // i32.add
    }

    /// Calculates a linear memory address relative to the call stack base address.
    fn calculateCallStackAddress(self: *WasmWriter) !void {
        try self.writeByte(0x20);  // local.get
        try self.writeU32Leb128(3);  // csp

        try self.scaleIndex(2);

        try self.writeByte(0x41);  // i32.const
        try self.writeSleb128(i32, CALL_STACK_BASE);

        try self.writeByte(0x6a);  // i32.add
    }

    /// Writes an arithmetic operation using the top two values on the stack.
    fn writeArithmetic(self: *WasmWriter, opcode: u8) !void {
        try self.calculateAddress(2);
        try self.loadFromStack(2);
        try self.loadFromStack(1);

        try self.writeByte(opcode);

        try self.handleI64(0x37);  // i64.store
        try self.moveSp(0x6b, 1);  // i32.sub
    }

    /// Loads an i64 value from the stack at the given offset.
    fn loadFromStack(self: *WasmWriter, offset: i64) !void {
        try self.calculateAddress(offset);
        try self.handleI64(0x29);  // i64.load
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

    /// Initializes and returns a `Compiler` instance.
    pub fn init(allocator: std.mem.Allocator, instructions: []const Instruction) Compiler {
        return Compiler{ .allocator = allocator, .instructions = instructions };
    }

    /// Compiles the instruction stream of the `Compiler` instance into a WebAssembly module.
    pub fn compile(self: *Compiler) ![]u8 {
        var labels = std.AutoHashMap(i64, usize).init(self.allocator);
        defer labels.deinit();

        for (self.instructions, 0..) |instruction, i| {
            switch (instruction) {
                .LABEL => |label| try labels.put(label, i),
                else => {}
            }
        }
        var body_buffer: std.ArrayList(u8) = .empty;
        defer body_buffer.deinit(self.allocator);

        var body_writer: WasmWriter = WasmWriter.init(self.allocator, &body_buffer);

        // Locals
        const locals: [5]u8 = .{
            0x02,  // 2 local groups
            0x02, 0x7e,  // 2 locals: i64
            0x02, 0x7f  // 2 locals: i32
        };
        for (locals) |byte| try body_writer.writeByte(byte);

        try body_writer.writeByte(0x41);  // i32.const
        try body_writer.writeSleb128(i32, 0);

        try body_writer.writeByte(0x21);  // local.set
        try body_writer.writeU32Leb128(2);  // ip

        try body_writer.writeByte(0x41);  // i32.const
        try body_writer.writeSleb128(i32, 0);

        try body_writer.writeByte(0x21);  // local.set
        try body_writer.writeU32Leb128(3);  // csp

        try body_writer.writeByte(0x03);  // loop
        try body_writer.writeByte(0x40);  // no result

        for (self.instructions, 0..) |instruction, i| {
            try body_writer.writeByte(0x20);  // local.get
            try body_writer.writeU32Leb128(2);  // ip

            try body_writer.writeByte(0x41);  // i32.const
            try body_writer.writeSleb128(i32, @intCast(i));

            try body_writer.writeByte(0x46);  // i32.eq

            try body_writer.writeByte(0x04);  // if
            try body_writer.writeByte(0x40);  // no result

            try body_writer.writeByte(0x41);  // i32.const
            try body_writer.writeSleb128(i32, @intCast(i + 1));

            try body_writer.writeByte(0x21);  // local.set
            try body_writer.writeU32Leb128(2);  // ip

            var terminate: bool = false;

            switch (instruction) {
                .PUSH => |v| {
                    try body_writer.calculateAddress(0);

                    try body_writer.writeByte(0x42);  // i64.const
                    try body_writer.writeSleb128(i64, v);

                    try body_writer.handleI64(0x37);  // i64.store
                    try body_writer.moveSp(0x6a, 1);  // i32.add
                },
                .DUP => {
                    try body_writer.calculateAddress(0);
                    try body_writer.loadFromStack(1);
                    try body_writer.handleI64(0x37);  // i64.store
                    try body_writer.moveSp(0x6a, 1);  // i32.add
                },
                .SWAP => {
                    try body_writer.loadFromStack(1);

                    try body_writer.writeByte(0x21);  // local.set
                    try body_writer.writeU32Leb128(0);  // tmp_a

                    try body_writer.loadFromStack(2);

                    try body_writer.writeByte(0x21);  // local.set
                    try body_writer.writeU32Leb128(1);  // tmp_b

                    try body_writer.calculateAddress(2);

                    try body_writer.writeByte(0x20);  // local.get
                    try body_writer.writeU32Leb128(0);  // tmp_a

                    try body_writer.handleI64(0x37);  // i64.store
                    try body_writer.calculateAddress(1);

                    try body_writer.writeByte(0x20);  // local.get
                    try body_writer.writeU32Leb128(1);  // tmp_b

                    try body_writer.handleI64(0x37);  // i64.store
                },
                .DROP => {
                    try body_writer.moveSp(0x6b, 1);  // i32.sub
                },
                .COPY => |v| {
                    if (v < 0) return error.StackError;

                    try body_writer.calculateAddress(0);
                    try body_writer.loadFromStack(v + 1);
                    try body_writer.handleI64(0x37);  // i64.store
                    try body_writer.moveSp(0x6a, 1);  // i32.add
                },
                .SLIDE => |v| {
                    if (v < 0) return error.StackError;

                    try body_writer.calculateAddress(v + 1);
                    try body_writer.loadFromStack(1);
                    try body_writer.handleI64(0x37);  // i64.store
                    try body_writer.moveSp(0x6b, v);  // i32.sub
                },
                .ADD => {
                    try body_writer.writeArithmetic(0x7c);  // i64.add
                },
                .SUB => {
                    try body_writer.writeArithmetic(0x7d);  // i64.sub
                },
                .MUL => {
                    try body_writer.writeArithmetic(0x7e);  // i64.mul
                },
                .DIV => {
                    try body_writer.writeArithmetic(0x7f);  // i64.div_s
                },
                .MOD => {
                    try body_writer.writeArithmetic(0x81);  // i64.rem_s
                },
                .READC => {
                    try body_writer.loadFromStack(1);
                    try body_writer.calculateHeapAddress();

                    try body_writer.writeByte(0x10);  // call
                    try body_writer.writeU32Leb128(0);

                    try body_writer.writeByte(0xad);  // i64.extend_i32_u

                    try body_writer.handleI64(0x37);  // i64.store
                    try body_writer.moveSp(0x6b, 1);  // i32.sub
                },
                .READI => {
                    try body_writer.loadFromStack(1);
                    try body_writer.calculateHeapAddress();

                    try body_writer.writeByte(0x10);  // call
                    try body_writer.writeU32Leb128(1);

                    try body_writer.handleI64(0x37);  // i64.store
                    try body_writer.moveSp(0x6b, 1);  // i32.sub
                },
                .PRINTC => {
                    try body_writer.loadFromStack(1);

                    try body_writer.writeByte(0xa7);  // i32.wrap_i64

                    try body_writer.writeByte(0x10);  // call
                    try body_writer.writeU32Leb128(2);

                    try body_writer.moveSp(0x6b, 1);  // i32.sub
                },
                .PRINTI => {
                    try body_writer.loadFromStack(1);

                    try body_writer.writeByte(0x10);  // call
                    try body_writer.writeU32Leb128(3);

                    try body_writer.moveSp(0x6b, 1);  // i32.sub
                },
                .STORE => {
                    try body_writer.loadFromStack(2);

                    try body_writer.calculateHeapAddress();

                    try body_writer.loadFromStack(1);
                    try body_writer.handleI64(0x37);  // i64.store
                    try body_writer.moveSp(0x6b, 2);  // i32.sub
                },
                .RETRIEVE => {
                    try body_writer.calculateAddress(1);
                    try body_writer.loadFromStack(1);

                    try body_writer.calculateHeapAddress();

                    try body_writer.handleI64(0x29);  // i64.load
                    try body_writer.handleI64(0x37);  // i64.store
                },
                .LABEL => {},  // No runtime op
                .CALL => |v| {
                    const target: usize = labels.get(v) orelse return error.LabelError;

                    try body_writer.calculateCallStackAddress();

                    try body_writer.writeByte(0x41);  // i32.const
                    try body_writer.writeSleb128(i32, @intCast(i + 1));

                    try body_writer.writeByte(0x36);  // i32.store
                    try body_writer.writeByte(0x02);  // align 4
                    try body_writer.writeByte(0x00);  // offset 0

                    try body_writer.writeByte(0x20);  // local.get
                    try body_writer.writeU32Leb128(3);  // csp

                    try body_writer.writeByte(0x41);  // i32.const
                    try body_writer.writeSleb128(i32, 1);

                    try body_writer.writeByte(0x6a);  // i32.add

                    try body_writer.writeByte(0x21);  // local.set
                    try body_writer.writeU32Leb128(3);  // csp

                    try body_writer.writeByte(0x41);  // i32.const
                    try body_writer.writeSleb128(i32, @intCast(target));

                    try body_writer.writeByte(0x21);  // local.set
                    try body_writer.writeU32Leb128(2);  // ip
                },
                .JMP => |v| {
                    const target: usize = labels.get(v) orelse return error.LabelError;

                    try body_writer.writeByte(0x41);  // i32.const
                    try body_writer.writeSleb128(i32, @intCast(target));

                    try body_writer.writeByte(0x21);  // local.set
                    try body_writer.writeU32Leb128(2);  // ip
                },
                .JZ => |v| {
                    const target: usize = labels.get(v) orelse return error.LabelError;

                    try body_writer.loadFromStack(1);
                    
                    try body_writer.writeByte(0x50);  // i64.eqz

                    try body_writer.moveSp(0x6b, 1);  // i32.sub

                    try body_writer.writeByte(0x04);  // if
                    try body_writer.writeByte(0x40);  // no result

                    try body_writer.writeByte(0x41);  // i32.const
                    try body_writer.writeSleb128(i32, @intCast(target));

                    try body_writer.writeByte(0x21);  // local.set
                    try body_writer.writeU32Leb128(2);  // ip

                    try body_writer.writeByte(0x0b);  // end
                },
                .JN => |v| {
                    const target: usize = labels.get(v) orelse return error.LabelError;

                    try body_writer.loadFromStack(1);

                    try body_writer.writeByte(0x42);  // i64.const
                    try body_writer.writeSleb128(i64, 0);
                    
                    try body_writer.writeByte(0x53);  // i64.lt_s

                    try body_writer.moveSp(0x6b, 1);  // i32.sub

                    try body_writer.writeByte(0x04);  // if
                    try body_writer.writeByte(0x40);  // no result

                    try body_writer.writeByte(0x41);  // i32.const
                    try body_writer.writeSleb128(i32, @intCast(target));

                    try body_writer.writeByte(0x21);  // local.set
                    try body_writer.writeU32Leb128(2);  // ip

                    try body_writer.writeByte(0x0b);  // end
                },
                .RET => {
                    try body_writer.writeByte(0x20);  // local.get
                    try body_writer.writeU32Leb128(3);

                    try body_writer.writeByte(0x45);  // i32.eqz

                    try body_writer.writeByte(0x04);  // if
                    try body_writer.writeByte(0x40);  // no result
                    try body_writer.writeByte(0x00);  // unreachable
                    try body_writer.writeByte(0x0b);  // end

                    try body_writer.writeByte(0x20);  // local.get
                    try body_writer.writeU32Leb128(3);  // csp

                    try body_writer.writeByte(0x41);  // i32.const
                    try body_writer.writeSleb128(i32, 1);

                    try body_writer.writeByte(0x6b);  // i32.sub

                    try body_writer.writeByte(0x21);  // local.set
                    try body_writer.writeU32Leb128(3);  // csp

                    try body_writer.calculateCallStackAddress();

                    try body_writer.writeByte(0x28);  // i32.load
                    try body_writer.writeByte(0x02);  // align 4
                    try body_writer.writeByte(0x00);  // offset 0

                    try body_writer.writeByte(0x21);  // local.set
                    try body_writer.writeU32Leb128(2);  // ip
                },
                .END => terminate = true
            }

            if (terminate) {
                try body_writer.writeByte(0x0f);  // return
            } else {
                try body_writer.writeByte(0x0c);  // br
                try body_writer.writeU32Leb128(1);
            }
            try body_writer.writeByte(0x0b);  // end
        }
        try body_writer.writeByte(0x0f);  // return
        try body_writer.writeByte(0x0b);  // end
        try body_writer.writeByte(0x0b);  // end

        var output_buffer: std.ArrayList(u8) = .empty;
        defer output_buffer.deinit(self.allocator);

        var output_writer: WasmWriter = WasmWriter.init(self.allocator, &output_buffer);

        // WASM magic and version
        for (WASM_MAGIC) |byte| try output_writer.writeByte(byte);
        for (WASM_VERSION) |byte| try output_writer.writeByte(byte);

        // Types
        const type_section: [20]u8 = .{
            0x05,  // 5 types
            0x60, 0x00, 0x00,  // Type 0: () -> ()
            0x60, 0x00, 0x01, 0x7f,  // Type 1: () -> i32
            0x60, 0x00, 0x01, 0x7e,  // Type 2: () -> i64
            0x60, 0x01, 0x7f, 0x00,  // Type 3: (i32) -> ()
            0x60, 0x01, 0x7e, 0x00   // Type 4: (i64) -> ()
        };
        try output_writer.writeSection(1, &type_section);

        // Imports
        var import_buffer: std.ArrayList(u8) = .empty;
        defer import_buffer.deinit(self.allocator);

        var import_writer: WasmWriter = WasmWriter.init(self.allocator, &import_buffer);

        try import_writer.writeByte(0x04);  // 4 imports

        // env.readc
        try import_writer.writeByte(0x03);
        for ("env") |byte| try import_writer.writeByte(byte);

        try import_writer.writeByte(0x05);
        for ("readc") |byte| try import_writer.writeByte(byte);

        try import_writer.writeByte(0x00);  // Function import
        try import_writer.writeByte(0x01);  // Type 1

        // env.readi
        try import_writer.writeByte(0x03);
        for ("env") |byte| try import_writer.writeByte(byte);

        try import_writer.writeByte(0x05);
        for ("readi") |byte| try import_writer.writeByte(byte);

        try import_writer.writeByte(0x00);  // Function import
        try import_writer.writeByte(0x02);  // Type 2

        // env.printc
        try import_writer.writeByte(0x03);
        for ("env") |byte| try import_writer.writeByte(byte);

        try import_writer.writeByte(0x06);
        for ("printc") |byte| try import_writer.writeByte(byte);

        try import_writer.writeByte(0x00);  // Function import
        try import_writer.writeByte(0x03);  // Type 3

        // env.printi
        try import_writer.writeByte(0x03);
        for ("env") |byte| try import_writer.writeByte(byte);

        try import_writer.writeByte(0x06);
        for ("printi") |byte| try import_writer.writeByte(byte);

        try import_writer.writeByte(0x00);  // Function import
        try import_writer.writeByte(0x04);  // Type 4

        try output_writer.writeSection(2, import_buffer.items);

        // Functions
        const function_section: [2]u8 = .{
            0x01,  // 1 function
            0x00  // Type 0
        };
        try output_writer.writeSection(3, &function_section);

        // Memories
        const memory_section: [3]u8 = .{
            0x01,  // 1 memory
            0x00,  // Minimum only
            0x02  // 2 pages
        };
        try output_writer.writeSection(5, &memory_section);

        // Globals
        const global_section: [6]u8 = .{
            0x01,  // 1 global
            0x7f,  // i32
            0x01,  // Mutable
            0x41, 0x00,  // i32.const 0
            0x0b  // end
        };
        try output_writer.writeSection(6, &global_section);

        // Exports
        const export_section: [18]u8 = .{
            0x03,  // 3 exports

            0x03, 'r', 'u', 'n',
            0x00, 0x04,  // Function 4

            0x03, 'm', 'e', 'm',
            0x02, 0x00,  // Memory 0

            0x02, 's', 'p',
            0x03, 0x00,  // Global 0
        };
        try output_writer.writeSection(7, &export_section);

        var code_buffer: std.ArrayList(u8) = .empty;
        defer code_buffer.deinit(self.allocator);

        var code_writer: WasmWriter = WasmWriter.init(self.allocator, &code_buffer);

        // Code
        try code_writer.writeByte(0x01);  // 1 function body
        try code_writer.writeU32Leb128(@intCast(body_buffer.items.len));
        for (body_buffer.items) |byte| try code_writer.writeByte(byte);

        try output_writer.writeSection(10, code_buffer.items);

        return try output_buffer.toOwnedSlice(self.allocator);
    }
};
