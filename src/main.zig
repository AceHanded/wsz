const std = @import("std");
const wsz = @import("wsz");
const lexer = wsz.lexer;
const parser = wsz.parser;
const VM = wsz.vm.VM;

pub fn main(init: std.process.Init) !void {
    const io: std.Io = init.io;
    const allocator: std.mem.Allocator = init.arena.allocator();
    const args = try init.minimal.args.toSlice(allocator);
    defer allocator.free(args);

    if (args.len != 2) {
        return std.log.info("Usage: wsz <file>", .{});
    }
    const file: std.Io.File = std.Io.Dir.cwd().openFile(io, args[1], .{ .mode = .read_only }) catch |err| {
        return std.log.err("{s}", .{ @errorName(err) });
    };
    defer file.close(io);

    var buffer: [4096]u8 = undefined;
    var file_reader: std.Io.File.Reader = file.reader(io, &buffer);
    const reader: *std.Io.Reader = &file_reader.interface;

    const contents: []u8 = try reader.allocRemaining(allocator, .unlimited);
    defer allocator.free(contents);

    var lex: lexer.Lexer = lexer.Lexer.init(allocator, contents);
    const tokens: []lexer.Token = lex.lex() catch |err| {
        return std.log.err("{s}", .{ @errorName(err) });
    };
    defer allocator.free(tokens);

    var parse: parser.Parser = parser.Parser.init(allocator, tokens);
    const instructions: []parser.Instruction = parse.parse() catch |err| {
        return std.log.err("{s}", .{ @errorName(err) });
    };
    defer allocator.free(instructions);

    var vm: VM = try VM.init(allocator, io, instructions);
    defer vm.deinit();

    vm.run() catch |err| {
        return std.log.err("{s}", .{ @errorName(err) });
    };
}
