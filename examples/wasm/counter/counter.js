const outputElement = document.getElementById("output");
const countElement = document.getElementById("count");
const clickButton = document.getElementById("click");
const resetButton = document.getElementById("reset");

function writeOutput(text) {
    outputElement ? outputElement.textContent += text : console.log(text);
}

function readByte() {
    const input = prompt("Enter a character:");
    if (input === null || input.length === 0) return null;

    const bytes = new TextEncoder().encode(input);

    return bytes[0] ?? null;
}

function readLine() {
    return prompt("Enter an integer:") ?? "0";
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
            writeOutput(String.fromCodePoint(value));
        },
        printi(value) {
            if (countElement) countElement.textContent = value.toString();
        }
    }
};

async function main() {
    const scriptUrl = document.currentScript?.src;
    if (!scriptUrl) throw new Error("Could not determine the host script URL.");

    const response = await fetch(new URL("counter.wasm", scriptUrl));
    if (!response.ok) throw new Error(`Failed to load Wasm: ${response.status}`);

    const wasm = await response.arrayBuffer();
    const { instance } = await WebAssembly.instantiate(wasm, imports);

    clickButton.onclick = () => instance.exports.run();
    resetButton.onclick = () => {
        instance.exports.reset();
        if (countElement) countElement.textContent = "0";
    }
}

main().catch(error => {
    writeOutput(`\nRuntime error: ${error.message}\n`);
    console.error(error);
});
