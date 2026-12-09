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
    pub fn lex(self: *Lexer) ![]Token {
        var token_type: TokenType = undefined;
        var tokens = try std.ArrayList(Token).initCapacity(self.allocator, 0);
        errdefer tokens.deinit(self.allocator);

        for (self.text) |char| {
            if (char != ' ' and char != '\t' and char != '\n') continue;
            
            switch (char) {
                ' ' => token_type = .SPACE,
                '\t' => token_type = .TAB,
                else => {
                    token_type = .LINEFEED;
                    self.lineno += 1;
                }
            }
            try tokens.append(self.allocator, Token{ .type = token_type, .lineno = self.lineno, .idx = self.idx });
            self.idx += 1;
        }
        return try tokens.toOwnedSlice(self.allocator);
    }
};
