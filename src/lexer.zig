const std = @import("std");

pub const TokenType = enum(u2) {
    SPACE,
    TAB,
    LINEFEED
};

/// A structure for storing information of an individual token.
pub const Token = struct {
    type: TokenType,
    lineno: usize,
    idx: usize,

    /// Prints a formatted `Token` to stdout.
    pub fn print(self: *const Token) void {
        std.debug.print("Token{{ .type = {s}, .lineno = {d}, .idx = {d} }}\n", .{ @tagName(self.type), self.lineno, self.idx });
    }
};

/// A structure for performing lexical analysis.
pub const Lexer = struct {
    allocator: std.mem.Allocator,
    text: []const u8,
    lineno: usize,
    idx: usize,

    /// Initializes and returns a `Lexer` instance.
    pub fn init(allocator: std.mem.Allocator, text: []const u8) Lexer {
        return Lexer{ .allocator = allocator, .text = text, .lineno = 1, .idx = 0 };
    }

    /// Performs lexical analysis on the source text of the `Lexer` instance.
    pub fn lex(self: *Lexer, debug: bool) ![]Token {
        var token_type: TokenType = undefined;
        var tokens: std.ArrayList(Token) = .empty;
        errdefer tokens.deinit(self.allocator);

        for (self.text) |char| {
            switch (char) {
                ' ' => token_type = .SPACE,
                '\t' => token_type = .TAB,
                '\n' => {
                    token_type = .LINEFEED;
                    self.lineno += 1;
                },
                else => continue
            }
            const token: Token = Token{ .type = token_type, .lineno = self.lineno, .idx = self.idx };
            if (debug) token.print();

            try tokens.append(self.allocator, token);
            self.idx += 1;
        }
        if (debug) std.debug.print("\n", .{});

        return try tokens.toOwnedSlice(self.allocator);
    }
};
