# wsz

[![CI](https://img.shields.io/github/actions/workflow/status/AceHanded/wsz/build-release.yml?style=for-the-badge)](https://github.com/AceHanded/wsz/actions/workflows/build-release.yml)
[![License](https://img.shields.io/github/license/AceHanded/wsz?style=for-the-badge)](https://github.com/AceHanded/wsz/blob/main/LICENSE)
[![ZigVersion](https://img.shields.io/badge/zig-0.17.1-yellow?style=for-the-badge&logo=zig)](https://ziglang.org/)
[![GitHubStars](https://img.shields.io/github/stars/AceHanded/wsz?style=for-the-badge&logo=github&labelColor=black)](https://github.com/AceHanded/wsz)
[![BuyMeACoffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-ffdd00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/acehand)

An interpreter and WebAssembly compiler for the esoteric programming language Whitespace.

> [!NOTE]
> The memory of virtual machine instances is persistent. This allows consecutive calls to `run` on the same instance to access stack and heap values left over from previous executions. Use the `reset` function to reset the state of the virtual machine.

> [!WARNING]
> The compiled WebAssembly uses signed 64-bit integers rather than arbitrary-precision integers. Consequently, it may be incompatible with some Whitespace programs.

## Installation

### Binaries

You can download one of the precompiled binaries from the [Releases](https://github.com/AceHanded/wsz/releases) section. Alternatively, you can build from source yourself with:

```ps1
git clone https://github.com/AceHanded/wsz.git
cd wsz
zig build
```

### Zig package

First, add the package as a dependency to your `build.zig.zon` with the following command.

```ps1
zig fetch --save git+https://github.com/AceHanded/wsz.git
```

Next, add the following code to your `build.zig` to register the dependency and allow the package to be imported.

```zig
const wsz = b.dependency("wsz", .{
    .target = target,
    .optimize = optimize,
});

exe.root_module.addImport("wsz", wsz.module("wsz"));
```

## Usage

```
Usage: wsz <input_file> [--compile=<output_file>] [--debug=(ALL|TOKEN|INSTRUCTION|NONE)]
Options:
  --compile=<output_file>               Wasm output file to compile the Whitespace program into.
  --debug=(ALL|TOKEN|INSTRUCTION|NONE)  Level of the debug prints (default: NONE).
```

## Examples

> [!TIP]
> The `examples/` folder contains sample Whitespace programs that can be used for testing.

Run the example "Hello, world!" program:
```ps1
wsz ".\examples\hello_world.ws"
```

Run the example "cat" program with all debug prints enabled:
```ps1
wsz ".\examples\cat.ws" --debug=ALL
```

Compile the example "factorial" program into freestanding Wasm, and run it using Node:
```ps1
cd ".\examples\wasm\factorial\"
wsz ".\factorial.ws" --compile=".\factorial.wasm"
node ".\factorial.js"
```

Compile the example "counter" program into freestanding Wasm, and serve it locally at http://127.0.0.1:8000 using Python's `http.server` module:
```ps1
cd ".\examples\wasm\counter\"
wsz ".\counter.ws" --compile=".\counter.wasm"
python -m http.server
```
