# partial_json

Read JSON while it is still arriving. For [Blood](https://github.com/anomalyco/blood).

[![ci](https://github.com/satyakwok/partial_json/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/satyakwok/partial_json/actions/workflows/ci.yml)

[Try it in your browser](https://satyakwok.github.io/partial_json/). It runs this parser on your own JSON.

## What you get

A model sends tool call arguments a few bytes at a time. After each chunk
you can read the document as far as it has arrived:

```text
chunk  {"city": "Jak
reads  {"city":"Jak"}
chunk  arta", "no
reads  {"city":"Jakarta"}
chunk  te": "bring an
reads  {"city":"Jakarta","note":"bring an"}
chunk   umbrella"}
reads  {"city":"Jakarta","note":"bring an umbrella"}
```

This is the output of `blood run tool_call.main`. A test compares it with
this file.

## Install

```sh
blood pkg add github:satyakwok/partial_json@v0.1.0
```

## Example

```blood
namespace short
pub fn main() -> u8 needs { std.sys.Stdio } {
    let limits = partial_json.Limits.new()
    let s = partial_json.Streamer.with_snapshot(limits)
    try {
        s.feed("{\"city\": \"Jak")?
        let _ = s.advance()?
        let .Some(doc) = s.snapshot() else { return 1 }
        std.sys.Stdio.write_out("${doc.to_json()}\n")?
        0
    } catch {
        partial_json.Error { .. } => 1,
        std.sys.IoError { .. } => 2,
    }
}
```

It prints `{"city":"Jak"}`. Run it with `blood run short.main`. A test
compares this block with `examples/short/main.blood`.

[examples/openrouter](examples/openrouter) shows the file a model is writing
while its tool call is still arriving. It runs offline, with no key.

## Why use it

- **Strict.** Invalid JSON is an error with its byte offset, line and
  column. It never guesses a repair. Check: `blood test -k limit` and
  `blood test -k fixture`.
- **Linear time.** A document fed one byte at a time costs 61 to 63 ns per
  byte for events and 79 to 83 ns per byte with the document kept, at 10 KB,
  100 KB and 1 MB. Check: `blood run --release partial_json_bench.main`.
- **Same results as the Rust parser.** Same events, errors and final values
  as `PushStreamer` of [reliakit-json](https://github.com/satyakwok/reliakit)
  on 7,310 inputs. Check: `blood test -k fixture`.
- **No access to your machine.** The package declares `caps: []`, so the
  Blood compiler checks that it cannot touch files or the network. Check:
  `package.blood` and `blood check`.
- **No dependencies, and limits on depth and size.** Check: `package.blood`
  and the table below.

## When not to use it

- You want broken JSON repaired. This library reports the error and stops.
- You have the whole document already. Use `std.json`.

## API

```blood
partial_json.Streamer.new(limits)            // events
partial_json.Streamer.with_snapshot(limits)  // events and the document so far
s.feed(chunk)       // store bytes, any split
s.finish()          // no more input
s.next_event()      // next Event, or NeedMoreData, or Eof after finish
s.advance()         // parse all fed bytes, return NeedMoreData or Eof
s.snapshot()        // Option<Value>, a view you can read but not change
```

| Call on a `Value` | Result |
|---|---|
| `v.kind()` | `Null`, `Bool`, `Number`, `String`, `Array` or `Object` |
| `v.get(key)` | member of an object |
| `v.len()` | items of an array or members of an object so far |
| `v.item(index)` | item of an array, or the value at that place in an object |
| `v.key_at(index)` | key at that place in an object, in arrival order |
| `v.as_str()` | text of a string |
| `v.as_number()` | exact source text of a number |
| `v.as_f64()`, `v.as_i64()`, `v.as_u64()` | the number, or `.None` if it does not fit |
| `v.as_bool()`, `v.is_null()` | literals |
| `v.to_json()` | compact JSON text |

Walk an object with `len`, `key_at` and `item`. A `Value` borrows the
streamer, so read what you need before the next `feed`, `next_event` or
`advance`.

What the document shows while it arrives:

- An array or object shows at its opening bracket and grows.
- A string shows at its opening quote and grows. It never ends in half a
  UTF-8 character or half an escape.
- A number shows when it is complete. `12` may still become `123`, so it
  needs the byte after it, or `finish`.
- `true`, `false` and `null` show when complete.
- A key shows when its value shows. An object never holds a key without a
  value.
- After an error the document stays as it was.

## Limits

Every streamer takes a `Limits` value. The defaults are those of the Rust
crate. They are set in `src/limits.blood`, and `blood test -k defaults`
checks them.

| Field | `Limits.new()` | `conservative()` | `permissive()` |
|---|---|---|---|
| `max_input_bytes` | 1 MiB | 64 KiB | 64 MiB |
| `max_depth` | 64 | 32 | 128 |
| `max_string_bytes` | 256 KiB | 16 KiB | 16 MiB |
| `max_key_bytes` | 16 KiB | 1 KiB | 256 KiB |
| `max_number_bytes` | 256 | 64 | 1,024 |
| `max_array_items` | 100,000 | 4,096 | 5,000,000 |
| `max_object_members` | 100,000 | 4,096 | 5,000,000 |
| `max_total_nodes` | 200,000 | 16,384 | 10,000,000 |
| `max_total_decoded_string_bytes` | 1 MiB | 64 KiB | 64 MiB |

Change single fields like this:

```blood
let limits = partial_json.Limits { max_depth: 8, ..partial_json.Limits.new() }
```

Going over a limit is an error of kind `LimitExceeded(...)`. Bytes past
`max_input_bytes` are not stored. Nesting does not use the call stack, so
depth is bounded by `max_depth` and nothing else.

## Errors

`partial_json.Error` has `kind`, `offset` (bytes from 0, across all chunks),
`line` and `column` (from 1, column counts bytes) and `path` (like
`$.a[1]`). `e.message()` gives one line:
`unexpected byte at byte 5, line 2, column 2, path: $[1]`.

After an error, every later call returns the same error.

Before `finish`, running out of input is not an error: `next_event` returns
`NeedMoreData`. It also returns `NeedMoreData` after a complete document
until `finish`, because a later byte could still be trailing data.

Size, UTF-8 and a byte-order mark at the start are checked when the parse
reaches the byte, not up front.

## Timings

Time to parse a document of tool calls fed one byte at a time, with a parse
after every byte. Command: `blood run --release partial_json_bench.main`,
run three times on Blood 0.0.23 on one idle x86-64 machine (Xeon Gold 6138).
The table holds the middle run. Each run reports its fastest pass.

| Mode | Bytes | ms | ns per byte |
|---|---|---|---|
| events | 10,135 | 0.613 | 60.5 |
| events | 100,059 | 6.134 | 61.3 |
| events | 1,000,133 | 62.820 | 62.8 |
| snapshot | 10,135 | 0.805 | 79.4 |
| snapshot | 100,059 | 8.100 | 80.9 |
| snapshot | 1,000,133 | 83.470 | 83.4 |

`blood test -k linear` feeds 1 MiB one byte at a time and checks that no
more than 4 looks per byte happen.

Looking up a key with `get` checks each key of that object in turn. Each new
key is checked against the other keys of its object: one by one up to 32
keys, then with a few binary searches over sorted runs. No hashing is used,
so chosen keys cannot slow it down.

## How it is tested

Run `blood check`, `blood test` and `blood lint`. `blood test` runs 47 tests.

- **Against Rust.** `tests/fixtures/rust_push.tsv` holds the events, errors
  and final values the Rust `PushStreamer` gives for 7,310 inputs. Each input
  runs in many chunkings, including every split into two chunks.
  `blood test -k fixture`.
- **Every cut point.** Four tool calls are cut at every byte. The document
  must stay valid JSON, never shrink, and show keys, numbers and literals at
  the right byte. `blood test -k "cut point"`.
- **Random bytes, deep nesting, every limit.** `blood test -k random`,
  `blood test -k nesting`, `blood test -k limit`.
- **This file.** The output block and the example above are compared with
  the real examples. `blood test -k README`.
- **A property test.** `src/verify_tests.blood` uses Blood's `verify`
  package, as a test dependency. It draws random documents, about half of
  them broken, and feeds each one whole and in random chunks. Both runs must
  give the same events, the same error and the same final value. 2,000
  trials with the default limits and 2,000 with tight limits.
  `blood test -k verify`.

What the property test does not prove: that the result is the same for every
input, or that the result is the right one. Sampled runs are evidence, not
proof. Whether the result is right is checked by the Rust fixture.

Differences from the Rust version: numbers are carried as their source text,
the document is a flat `Value` view and not a tree, `Limits` is a plain
struct without `with_*` builders, `Error.path` is text, and there is no
`parse` in this package to compare with.

Tested on Blood 0.0.23.

Experimental: Blood is pre-alpha and may break this.

See [CONTRIBUTING.md](CONTRIBUTING.md) to send a change and [SECURITY.md](SECURITY.md) to report a security problem.

## License

MIT
