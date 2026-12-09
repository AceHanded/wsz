const std = @import("std");
const Token = @import("lexer.zig").Token;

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
    PUSH: i64,
    DUP,
    SWAP,
    DROP,
    COPY: i64,
    SLIDE: i64,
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
    LABEL: i64,
    CALL: i64,
    JMP: i64,
    JZ: i64,
    JN: i64,
    RET,
    END,

    /// Prints a formatted `Instruction` to stdout.
    pub fn print(self: *const Instruction) void {
        const tag = std.meta.activeTag(self.*);

        switch (self.*) {
            .PUSH, .COPY, .SLIDE, .LABEL, .CALL, .JMP, .JZ, .JN => |v| std.debug.print("{s} {d}\n", .{ @tagName(tag), v }),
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
    fn parseLabel(self: *Parser) !i64 {
        var value: i64 = 0;

        while (self.next()) |token| {
            switch (token.type) {
                .SPACE => value = (value << 1),
                .TAB => value = (value << 1) | 1,
                else => break
            }
        }
        return value;
    }

    /// Parses a signed binary integer.
    fn parseNumber(self: *Parser) !i64 {
        const sign_token: Token = self.next() orelse return error.UnexpectedEOF;

        const sign: i2 = switch (sign_token.type) {
            .SPACE => 1,
            .TAB => -1,
            else => return error.InvalidInstruction
        };
        return sign * try self.parseLabel();
    }

    /// Parses a stack manipulation operation.
    fn parseStack(self: *Parser) !Instruction {
        const first: Token = self.next() orelse return error.UnexpectedEOF;

        switch (first.type) {
            .SPACE => {
                const num: i64 = try self.parseNumber();
                return Instruction{ .PUSH = num };
            },
            .TAB => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => {
                        const num: i64 = try self.parseNumber();
                        return Instruction{ .COPY = num };
                    },
                    .TAB => return error.InvalidInstruction,
                    else => {
                        const num: i64 = try self.parseNumber();
                        return Instruction{ .SLIDE = num };
                    }
                }
            },
            else => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => return .DUP,
                    .TAB => return .SWAP,
                    else => return .DROP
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
                    else => return .MUL
                }
            },
            .TAB => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => return .DIV,
                    .TAB => return .MOD,
                    else => return error.InvalidInstruction
                }
            },
            else => return error.InvalidInstruction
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
                    else => return error.InvalidInstruction
                }
            },
            .TAB => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => return .READC,
                    .TAB => return .READI,
                    else => return error.InvalidInstruction
                }
            },
            else => return error.InvalidInstruction
        }
    }

    /// Parses a heap access operation.
    fn parseHeap(self: *Parser) !Instruction {
        const first: Token = self.next() orelse return error.UnexpectedEOF;

        switch (first.type) {
            .SPACE => return .STORE,
            .TAB => return .RETRIEVE,
            else => return error.InvalidInstruction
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
                        const label: i64 = try self.parseLabel();
                        return Instruction{ .LABEL = label };
                    },
                    .TAB => {
                        const label: i64 = try self.parseLabel();
                        return Instruction{ .CALL = label };
                    },
                    else => {
                        const label: i64 = try self.parseLabel();
                        return Instruction{ .JMP = label };
                    }
                }
            },
            .TAB => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => {
                        const label: i64 = try self.parseLabel();
                        return Instruction{ .JZ = label };
                    },
                    .TAB => {
                        const label: i64 = try self.parseLabel();
                        return Instruction{ .JN = label };
                    },
                    else => return .RET
                }
            },
            else => {
                const second: Token = self.next() orelse return error.UnexpectedEOF;

                switch (second.type) {
                    .SPACE => return error.InvalidInstruction,
                    .TAB => return error.InvalidInstruction,
                    else => return .END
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
                    else => return self.parseIO()
                }
            },
            else => return self.parseFlow()
        }
    }

    /// Returns the current token and advances the parsing index.
    fn next(self: *Parser) ?Token {
        const token: ?Token = self.peek();
        if (token != null) self.idx += 1;

        return token;
    }

    /// Returns the current token without advancing the parsing index.
    pub fn peek(self: *Parser) ?Token {
        if (self.idx >= self.tokens.len) return null;
        
        return self.tokens[self.idx];
    }

    /// Initializes and returns a `Parser` instance.
    pub fn init(allocator: std.mem.Allocator, tokens: []const Token) Parser {
        return Parser{ .allocator = allocator, .tokens = tokens, .idx = 0 };
    }

    /// Parses the token stream of the `Parser` instance.
    pub fn parse(self: *Parser) ![]Instruction {
        var instructions: std.ArrayList(Instruction) = try std.ArrayList(Instruction).initCapacity(self.allocator, 0);
        errdefer instructions.deinit(self.allocator);

        while (self.peek() != null) {
            const instruction: Instruction = try self.parseInstruction();
            try instructions.append(self.allocator, instruction);
        }
        return try instructions.toOwnedSlice(self.allocator);
    }
};
