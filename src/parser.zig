const std = @import("std");
const Token = @import("lexer.zig").Token;
const BigInt = std.math.big.int.Managed;

pub const InstructionType = enum(u5) {
    PUSH,
    DUP,
    SWAP,
    DROP,
    COPY,
    SLIDE,
    ADD,
    SUB,
    MUL,
    DIV,
    MOD,
    READC,
    READI,
    PRINTC,
    PRINTI,
    STORE,
    RETRIEVE,
    LABEL,
    CALL,
    JMP,
    JZ,
    JN,
    RET,
    END
};

/// A union for defining the instruction set.
pub const Instruction = union(InstructionType) {
    // Stack
    PUSH: BigInt,
    DUP,
    SWAP,
    DROP,
    COPY: isize,
    SLIDE: isize,
    // Arithmetic
    ADD,
    SUB,
    MUL,
    DIV,
    MOD,
    // I/O
    READC,
    READI,
    PRINTC,
    PRINTI,
    // Heap
    STORE,
    RETRIEVE,
    // Flow
    LABEL: []const u8,
    CALL: []const u8,
    JMP: []const u8,
    JZ: []const u8,
    JN: []const u8,
    RET,
    END,

    /// Prints a formatted `Instruction` to stdout.
    pub fn print(self: *const Instruction, allocator: std.mem.Allocator) !void {
        const tag = std.meta.activeTag(self.*);

        switch (self.*) {
            .PUSH => |v| {
                const decimal: []u8 = try v.toString(allocator, 10, .lower);
                defer allocator.free(decimal);

                std.debug.print("{s} {s}\n", .{ @tagName(tag), decimal });
            },
            .COPY, .SLIDE => |v| std.debug.print("{s} {d}\n", .{ @tagName(tag), v }),
            .LABEL, .CALL, .JMP, .JZ, .JN => |v| std.debug.print("{s} {s}\n", .{ @tagName(tag), v }),
            else => std.debug.print("{s}\n", .{ @tagName(tag) })
        }
    }
};

/// A structure for parsing tokens into complete instructions.
pub const Parser = struct {
    allocator: std.mem.Allocator,
    tokens: []const Token,
    idx: usize,

    /// Parses a binary label identifier.
    fn parseLabel(self: *Parser) ![]const u8 {
        var value: std.ArrayList(u8) = .empty;

        while (self.next()) |token| {
            switch (token.type) {
                .SPACE => try value.append(self.allocator, '0'),
                .TAB => try value.append(self.allocator, '1'),
                .LINEFEED => return try value.toOwnedSlice(self.allocator)
            }
        }
        return error.UnexpectedEOF;
    }

    /// Parses a signed binary integer.
    fn parseNumber(self: *Parser) !BigInt {
        const sign_token: Token = self.next() orelse return error.UnexpectedEOF;

        const negative: bool = switch (sign_token.type) {
            .SPACE => false,
            .TAB => true,
            .LINEFEED => return error.InvalidInstruction
        };
        var value: BigInt = try BigInt.init(self.allocator);
        errdefer value.deinit();

        while (self.next()) |token| {
            switch (token.type) {
                .SPACE => try value.shiftLeft(&value, 1),
                .TAB => {
                    try value.shiftLeft(&value, 1);
                    try value.addScalar(&value, 1);
                },
                .LINEFEED => {
                    if (negative) value.negate();

                    return value;
                }
            }
        }
        return error.UnexpectedEOF;
    }

    /// Parses a stack manipulation operation.
    fn parseStack(self: *Parser) !Instruction {
        const first: Token = self.next() orelse return error.UnexpectedEOF;

        switch (first.type) {
            .SPACE => {
                return Instruction{ .PUSH = try self.parseNumber() };
            },
            .TAB => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => {
                        var value: BigInt = try self.parseNumber();
                        defer value.deinit();

                        return Instruction{ .COPY = try value.toInt(isize) };
                    },
                    .TAB => return error.InvalidInstruction,
                    .LINEFEED => {
                        var value: BigInt = try self.parseNumber();
                        defer value.deinit();

                        return Instruction{ .SLIDE = try value.toInt(isize) };
                    }
                }
            },
            .LINEFEED => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => return .DUP,
                    .TAB => return .SWAP,
                    .LINEFEED => return .DROP
                }
            }
        }
    }

    /// Parses an arithmetic operation.
    fn parseArithmetic(self: *Parser) !Instruction {
        const first: Token = self.next() orelse return error.UnexpectedEOF;

        switch (first.type) {
            .SPACE => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => return .ADD,
                    .TAB => return .SUB,
                    .LINEFEED => return .MUL
                }
            },
            .TAB => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => return .DIV,
                    .TAB => return .MOD,
                    .LINEFEED => return error.InvalidInstruction
                }
            },
            .LINEFEED => return error.InvalidInstruction
        }
    }

    /// Parses an I/O operation.
    fn parseIO(self: *Parser) !Instruction {
        const first: Token = self.next() orelse return error.UnexpectedEOF;

        switch (first.type) {
            .SPACE => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => return .PRINTC,
                    .TAB => return .PRINTI,
                    .LINEFEED => return error.InvalidInstruction
                }
            },
            .TAB => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => return .READC,
                    .TAB => return .READI,
                    .LINEFEED => return error.InvalidInstruction
                }
            },
            .LINEFEED => return error.InvalidInstruction
        }
    }

    /// Parses a heap access operation.
    fn parseHeap(self: *Parser) !Instruction {
        const first: Token = self.next() orelse return error.UnexpectedEOF;

        switch (first.type) {
            .SPACE => return .STORE,
            .TAB => return .RETRIEVE,
            .LINEFEED => return error.InvalidInstruction
        }
    }

    /// Parses a flow control operation.
    fn parseFlow(self: *Parser) !Instruction {
        const first: Token = self.next() orelse return error.UnexpectedEOF;

        switch (first.type) {
            .SPACE => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => {
                        return Instruction{ .LABEL = try self.parseLabel() };
                    },
                    .TAB => {
                        return Instruction{ .CALL = try self.parseLabel() };
                    },
                    .LINEFEED => {
                        return Instruction{ .JMP = try self.parseLabel() };
                    }
                }
            },
            .TAB => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => {
                        return Instruction{ .JZ = try self.parseLabel() };
                    },
                    .TAB => {
                        return Instruction{ .JN = try self.parseLabel() };
                    },
                    .LINEFEED => return .RET
                }
            },
            .LINEFEED => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => return error.InvalidInstruction,
                    .TAB => return error.InvalidInstruction,
                    .LINEFEED => return .END
                }
            }
        }
    }

    /// Parses a single instruction based on the Instruction Modification Parameter (IMP).
    fn parseInstruction(self: *Parser) !Instruction {
        const first: Token = self.next() orelse return error.UnexpectedEOF;

        switch (first.type) {
            .SPACE => return self.parseStack(),
            .TAB => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => return self.parseArithmetic(),
                    .TAB => return self.parseHeap(),
                    .LINEFEED => return self.parseIO()
                }
            },
            .LINEFEED => return self.parseFlow()
        }
    }

    /// Returns the current token and advances the parsing index.
    fn next(self: *Parser) ?Token {
        const token: ?Token = self.peek();
        if (token != null) self.idx += 1;

        return token;
    }

    /// Returns the current token without advancing the parsing index.
    fn peek(self: *Parser) ?Token {
        if (self.idx >= self.tokens.len) return null;
        
        return self.tokens[self.idx];
    }

    /// Initializes and returns a `Parser` instance.
    pub fn init(allocator: std.mem.Allocator, tokens: []const Token) Parser {
        return Parser{ .allocator = allocator, .tokens = tokens, .idx = 0 };
    }

    /// Parses the token stream of the `Parser` instance.
    pub fn parse(self: *Parser, debug: bool) ![]Instruction {
        var instructions: std.ArrayList(Instruction) = .empty;
        errdefer instructions.deinit(self.allocator);

        while (self.peek() != null) {
            const instruction: Instruction = try self.parseInstruction();
            if (debug) try instruction.print(self.allocator);

            try instructions.append(self.allocator, instruction);
        }
        if (debug) std.debug.print("\n", .{});

        return try instructions.toOwnedSlice(self.allocator);
    }
};
