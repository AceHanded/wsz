# wsz

[![CI](https://img.shields.io/github/actions/workflow/status/AceHanded/wsz/build-release.yml?style=for-the-badge)](https://github.com/AceHanded/wsz/actions/workflows/build-release.yml)
[![License](https://img.shields.io/github/license/AceHanded/wsz?style=for-the-badge)](https://github.com/AceHanded/wsz/blob/main/LICENSE)
[![ZigVersion](https://img.shields.io/badge/zig-0.17.1-yellow?style=for-the-badge&logo=zig)](https://ziglang.org/)
[![GitHubStars](https://img.shields.io/github/stars/AceHanded/wsz?style=for-the-badge&logo=github&labelColor=black)](https://github.com/AceHanded/wsz)
[![BuyMeACoffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-ffdd00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/acehand)

An interpreter and WebAssembly compiler for the esoteric programming language Whitespace, implemented in Zig.

## Installation

You can download one of the precompiled binaries from the [Releases](https://github.com/AceHanded/wsz/releases) section. Alternatively, you can build from source yourself with:

```ps1
git clone https://github.com/AceHanded/wsz.git
cd wsz
zig build
```

## Usage

```
Usage: wsz <input_file> [--compile=<output_file>] [--debug=(ALL|TOKEN|INSTRUCTION|NONE)]
Options:
  --compile=<output_file>               WASM output file to compile the Whitespace program into.
  --debug=(ALL|TOKEN|INSTRUCTION|NONE)  Level of the debug prints (default: NONE).
```

## Examples

> [!NOTE]
> The `examples/` folder contains sample Whitespace programs that can be used for testing.

Run the example "Hello, world!" program:
```ps1
wsz ".\examples\hello_world.ws"
```

Run the example "cat" program with all debug prints enabled:
```ps1
wsz ".\examples\cat.ws" --debug=ALL
```

Compile the example "factorial" program into freestanding WASM, and run it using Node:
```ps1
wsz ".\examples\wasm\factorial\factorial.ws" --compile=".\examples\wasm\factorial\factorial.wasm"
node ".\examples\wasm\factorial\factorial.js"
```

Compile the example "counter" program into freestanding WASM, and serve it locally at http://127.0.0.1:8000 using Python's `http.server` module:
```ps1
wsz ".\examples\wasm\counter\counter.ws" --compile=".\examples\wasm\counter\counter.wasm"
cd ".\examples\wasm\counter\"
python -m http.server
```
