# json_stream

Read JSON while it is still arriving, for the [Blood](https://github.com/anomalyco/blood) language.

Experimental: Blood is pre-alpha and may break this.

Tested on Blood 0.0.23.

## What it does

A model sends a tool call as JSON, a few bytes at a time. `json_stream` takes
those bytes in chunks of any size and lets you:

- pull events (`ObjectStart`, `Key`, `String`, ...) as soon as they are final, or
- read the document parsed so far at any time, with a string that is still
  arriving visible up to the last complete character.

It is strict. Invalid JSON is an error with its byte offset, line and column.
It never guesses a repair. After an error every later call returns the same
error.

It is a port of `PushStreamer` from the Rust crate
[reliakit-json](https://github.com/satyakwok/reliakit). No FFI, no unsafe, no
runtime dependencies.

The package declares `caps: []`. With that, the Blood compiler checks that
the library cannot use files, the network, the clock or any other host
service. It can only work on the bytes you give it.

## Install

```sh
blood pkg add github:satyakwok/blood-json-stream@v0.1.0 --name json_stream
```

`--name json_stream` is needed: Blood takes the package name from the
repository name by default, and refuses names with a `-`.

## Example

```blood
namespace app

pub fn main() -> u8 needs { std.sys.Stdio } {
    let s = json_stream.Streamer.with_snapshot(json_stream.Limits.new())
    let chunks = ["{\"path\": \"a.txt\", \"con", "tent\": \"line 1\\nli", "ne 2\", \"append\": fal", "se}"]
    try {
        for chunk in chunks {
            s.feed(chunk)?
            let _ = s.advance()?
            if s.snapshot() is .Some(doc) {
                std.sys.Stdio.write_out("${doc.to_json()}\n")?
            }
        }
        // No more input. A document that is cut short is an error here.
        s.finish()?
        let _ = s.advance()?
        0
    } catch {
        json_stream.Error { .. } => 1,
        std.sys.IoError { .. } => 2,
    }
}
```

It prints:

```text
{"path":"a.txt"}
{"path":"a.txt","content":"line 1\nli"}
{"path":"a.txt","content":"line 1\nline 2"}
{"path":"a.txt","content":"line 1\nline 2","append":false}
```

A longer example is in `examples/tool_call`. Run it from this repository with
`blood run tool_call.main`.

## API

```blood
json_stream.Streamer.new(limits)            // events only
json_stream.Streamer.with_snapshot(limits)  // events and the document so far
s.feed(chunk)       // store bytes, any split, fails { json_stream.Error }
s.finish()          // no more input
s.next_event()      // next Event, or NeedMoreData, or Eof after finish
s.advance()         // parse all fed bytes, return NeedMoreData or Eof
s.snapshot()        // Option<Value>, a read-only view
```

Reads on a `Value`:

| Call | Result |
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

Walk an object with `len`, `key_at` and `item`.

A `Value` borrows the streamer. Read what you need before the next `feed`,
`next_event` or `advance`.

### What the snapshot shows

- An array or object shows at its opening bracket and grows.
- A string shows at its opening quote and grows. It never ends in half a
  UTF-8 character or half an escape.
- A number shows only when it is complete. `12` may still become `123`, so
  it needs the byte after it, or `finish`.
- `true`, `false` and `null` show only when complete.
- A key shows when its value shows. So a key with a string, array or object
  shows at the first byte of that value, and a key with a number or literal
  shows when that value is complete. An object never holds a key without a
  value.
- After an error the snapshot stays as it was.

### Errors

`json_stream.Error` has `kind`, `offset` (bytes from 0, across all chunks),
`line` and `column` (from 1, column counts bytes) and `path` (like `$.a[1]`).
`e.message()` gives one line of text:
`unexpected byte at byte 5, line 2, column 2, path: $[1]`.

Before `finish`, running out of input is not an error. `next_event` returns
`NeedMoreData`. It also returns `NeedMoreData` after a complete document
until `finish`, because a later byte could still be trailing data.

Checks that need the whole input in a batch parser run here when the parse
reaches the byte: size, UTF-8, and a byte-order mark at the start (an error
of kind `InvalidUtf8` at offset 0).

## Limits

Every streamer takes a `Limits` value. The defaults are the ones of the Rust
crate.

| Field | `Limits.new()` | `conservative()` | `permissive()` |
|---|---|---|---|
| `max_input_bytes` | 1 MiB | 64 KiB | 64 MiB |
| `max_depth` | 64 | 32 | 128 |
| `max_string_bytes` | 256 KiB | 16 KiB | 16 MiB |
| `max_key_bytes` | 16 KiB | 1 KiB | 256 KiB |
| `max_number_bytes` | 256 | 64 | 1024 |
| `max_array_items` | 100,000 | 4,096 | 5,000,000 |
| `max_object_members` | 100,000 | 4,096 | 5,000,000 |
| `max_total_nodes` | 200,000 | 16,384 | 10,000,000 |
| `max_total_decoded_string_bytes` | 1 MiB | 64 KiB | 64 MiB |

Change single fields like this:

```blood
let limits = json_stream.Limits { max_depth: 8, ..json_stream.Limits.new() }
```

Going over a limit is an error of kind `LimitExceeded(...)`. Bytes past
`max_input_bytes` are not stored.

## Cost

`feed` only stores bytes. Each byte is looked at a bounded number of times,
whatever the chunk sizes, so total work is linear in the input. A test feeds
1 MiB one byte at a time and checks that at most 4 looks per byte happen.

Time for a document of tool calls fed one byte at a time, parsed after every
byte (`blood run --release json_stream_bench.main`, one x86-64 machine, best
of 5 to 20 runs):

| Mode | 10 KB | 100 KB | 1 MB |
|---|---|---|---|
| events | 0.6 ms | 6.0 ms | 59.9 ms |
| snapshot | 0.7 ms | 7.5 ms | 82.6 ms |

Parsed bytes are dropped at the next `feed`. Without a snapshot, memory is
bounded by the limits plus the bytes fed and not yet parsed. With a snapshot
the document so far is kept.

Nesting does not use the call stack: the parser, the snapshot and `to_json`
use loops, so depth is bounded only by `max_depth`.

Looking up a key with `get` checks each key of that object in turn.

Each new key is checked against the other keys of its object: one by one
up to 32 keys, then with a few binary searches over sorted runs. No hashing
is used, so chosen keys cannot slow it down.

## Differences from the Rust version

- `Event.Number` and `Value.as_number` carry the number as its source text.
  There is no `JsonNumber` type. `as_f64`, `as_i64` and `as_u64` return
  `.None` where Rust returns an error.
- The snapshot is a read-only `Value` view, not a `JsonValue` tree. An object
  is walked with `len`, `key_at` and `item` instead of `iter()`.
- `Limits` is a plain struct with public fields. There are no `with_*`
  builders.
- `Error.path` is text (`$.a[1]`), not a list of segments.
- There is no `parse` and no borrowed `Streamer` here, so "same result as
  `parse`" is not tested in this repository. The tests compare with the
  output of the Rust `PushStreamer` instead.
- Duplicate keys are found with sorted runs instead of a `BTreeSet`.

## Development

```sh
blood check
blood test
blood lint
```

`tests/fixtures/rust_push.tsv` holds the events, errors and final values the
Rust `PushStreamer` gives for 7,310 inputs. The tests run each input in many
chunkings, including every split into two chunks, and compare.

### The property test

`src/verify_tests.blood` uses Blood's `verify` package, as a test dependency
only. It draws random documents, about half of them broken (a flipped bit, a
cut, an extra byte, a byte that is not UTF-8), and feeds each one whole and
in random chunks. Both runs must give the same events, the same error and
the same final value. It runs 2,000 trials with the default limits and 2,000
with tight limits, from fixed seeds, and shrinks a failing input.

What it shows: on the sampled inputs, the result does not depend on how the
input is split. What it does not show: that this holds for every input, or
that the result is the right one. Sampled runs are evidence, not proof.
Whether the result is right is checked by the Rust fixture above.

## License

MIT
