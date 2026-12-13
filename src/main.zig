const std = @import("std");
const wsz = @import("wsz");
const lexer = wsz.lexer;
const parser = wsz.parser;
const Compiler = wsz.compiler.Compiler;
const Vm = wsz.vm.Vm;

const DebugLevel = enum(u2) {
    ALL,
    TOKEN,
    INSTRUCTION,
    NONE
};

/// Prints the usage info log message.
fn printUsage() void {
    return std.log.info(
        \\
        \\Usage: wsz <input_file> [--compile=<output_file>] [--debug=(ALL|TOKEN|INSTRUCTION|NONE)]
        \\Options:
        \\  --compile=<output_file>               Wasm output file to compile the Whitespace program into.
        \\  --debug=(ALL|TOKEN|INSTRUCTION|NONE)  Level of the debug prints (default: NONE).
    , .{});
}

pub fn main(init: std.process.Init) !void {
    const io: std.Io = init.io;
    const allocator: std.mem.Allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    defer allocator.free(args);

    if (args.len != 2 and args.len != 3 and args.len != 4) {
        return printUsage();
    }
    var wasm_path: []const u8 = "";
    var debug_level: DebugLevel = .NONE;
    var interpret: bool = true;

    if (args.len != 2) {
        for (args[2..]) |arg| {
            if (std.mem.startsWith(u8, arg, "--compile=")) {
                wasm_path = arg["--compile=".len..];
                if (!std.mem.eql(u8, std.fs.path.extension(wasm_path), ".wasm")) return std.log.err("error.InvalidExtension", .{});

                interpret = false;
            } else if (std.mem.startsWith(u8, arg, "--debug=")) {
                const level: []const u8 = arg["--debug=".len..];
                if (level.len == 0) return printUsage();

                debug_level = std.meta.stringToEnum(DebugLevel, level) orelse {
                    return printUsage();
                };
            } else {
                return printUsage();
            }
        }
    }
    const file: std.Io.File = std.Io.Dir.cwd().openFile(io, args[1], .{ .mode = .read_only }) catch |err| {
        return std.log.err("{s}", .{ @errorName(err) });
    };
    defer file.close(io);

    var buffer: [1024]u8 = undefined;
    var file_reader: std.Io.File.Reader = file.reader(io, &buffer);
    const reader: *std.Io.Reader = &file_reader.interface;

    const contents: []u8 = try reader.allocRemaining(allocator, .unlimited);
    defer allocator.free(contents);

    var lex: lexer.Lexer = lexer.Lexer.init(allocator, contents);
    const tokens: []lexer.Token = lex.lex() catch |err| {
        return std.log.err("{s}", .{ @errorName(err) });
    };
    defer allocator.free(tokens);

    if (debug_level == .ALL or debug_level == .TOKEN) {
        for (tokens) |token| {
            token.print();
        }
        std.debug.print("\n", .{});
    }
    var parse: parser.Parser = parser.Parser.init(allocator, tokens);
    const instructions: []parser.Instruction = parse.parse() catch |err| {
        return std.log.err("{s}", .{ @errorName(err) });
    };
    defer allocator.free(instructions);

    if (debug_level == .ALL or debug_level == .INSTRUCTION) {
        for (instructions) |instruction| {
            instruction.print();
        }
        std.debug.print("\n", .{});
    }

    if (interpret) {
        var vm: Vm = try Vm.init(allocator, io, instructions);
        defer vm.deinit();

        vm.run() catch |err| {
            return std.log.err("{s}", .{ @errorName(err) });
        };
        return;
    }
    var compile: Compiler = Compiler.init(allocator, instructions);
    const wasm_bytes: []u8 = compile.compile() catch |err| {
        return std.log.err("{s}", .{ @errorName(err) });
    };
    defer allocator.free(wasm_bytes);

    const wasm_file: std.Io.File = std.Io.Dir.cwd().createFile(io, wasm_path, .{}) catch |err| {
        return std.log.err("{s}", .{ @errorName(err) });
    };
    defer wasm_file.close(io);

    try wasm_file.writeStreamingAll(io, wasm_bytes);
}
