# wsz

[![CI](https://img.shields.io/github/actions/workflow/status/AceHanded/wsz/build-release.yml?style=for-the-badge)](https://github.com/AceHanded/wsz/actions/workflows/build-release.yml)
[![License](https://img.shields.io/github/license/AceHanded/wsz?style=for-the-badge)](https://github.com/AceHanded/wsz/blob/main/LICENSE)
[![ZigVersion](https://img.shields.io/badge/zig-0.17.1-yellow?style=for-the-badge&logo=zig)](https://ziglang.org/)
[![GitHubStars](https://img.shields.io/github/stars/AceHanded/wsz?style=for-the-badge&logo=github&labelColor=black)](https://github.com/AceHanded/wsz)
[![BuyMeACoffee](https://img.shields.io/badge/Buy%20Me%20a%20Coffee-ffdd00?style=for-the-badge&logo=buy-me-a-coffee&logoColor=black)](https://buymeacoffee.com/acehand)

An interpreter for the esoteric programming language Whitespace, implemented in Zig.

## Installation

You can download one of the precompiled binaries from the [Releases](https://github.com/AceHanded/wsz/releases) section. Alternatively, you can build from source yourself with:

```ps1
git clone https://github.com/AceHanded/wsz.git
cd wsz
zig build
```

Or with Docker:

```ps1
docker build -t wsz https://github.com/AceHanded/wsz.git
```

## Usage

```
Usage: wsz <file>
```

## Examples

> [!NOTE]
> The `examples/` folder contains sample Whitespace programs that can be used for testing.

Run the example "Hello, world!" program:
```ps1
wsz ".\examples\hello_world.ws"
```
