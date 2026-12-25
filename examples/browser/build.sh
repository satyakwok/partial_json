#!/bin/sh
# Builds the parser for WebAssembly and writes docs/index.html, one file that
# needs no server. Needs wasm-ld (package lld) and node. Set BLOOD_WASM_LD if
# wasm-ld is not on the PATH.
set -e
cd "$(dirname "$0")"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
blood pkg fetch
blood build live_demo --release --opt s --emit cdylib --target wasm32-unknown-unknown -o "$work/demo.wasm"
node -e 'const f=require("fs");f.writeFileSync("../../docs/index.html",f.readFileSync("page.html","utf8").replace("WASM_BASE64",()=>f.readFileSync(process.argv[1]).toString("base64")))' "$work/demo.wasm"
