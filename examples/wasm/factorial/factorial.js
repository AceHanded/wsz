const fs = require("node:fs");

function readByte() {
    const buffer = Buffer.alloc(1);
    const bytesRead = fs.readSync(0, buffer, 0, 1, null);

    return bytesRead === 0 ? null : buffer[0];
}

function readLine() {
    let result = "";

    while (true) {
        const byte = readByte();

        if (byte === null || byte === 10) break;
        if (byte !== 13) result += String.fromCharCode(byte);
    }
    return result;
}

const imports = {
    env: {
        readc() {
            return readByte() ?? 0;
        },
        readi() {
            return BigInt(readLine().trim());
        },
        printc(value) {
            process.stdout.write(String.fromCodePoint(value));
        },
        printi(value) {
            process.stdout.write(value.toString());
        }
    }
};

async function main() {
    const wasm = fs.readFileSync(__dirname + "/factorial.wasm");
    const { instance } = await WebAssembly.instantiate(wasm, imports);

    instance.exports.run();
}
main().catch(console.error);
