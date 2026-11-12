---
id: buffers-and-streams
title: "Buffers and streams"
summary: "Node handles raw binary data with `Buffer` — a typed subclass of the web-standard `Uint8Array` — and handles data that arrives in pieces with streams, which you read with a `for await` loop. This lesson builds a Buffer from text, converts it to and from hex and base64, lets the compiler reject a mistyped encoding name through the `BufferEncoding` union, and then collects a readable stream chunk by chunk — the same async-iteration pattern you already know, applied to I/O."
minutes: 26
objectives:
  - "Create a `Buffer` from a string and read its byte length"
  - "Convert a Buffer between text, hex and base64 with `toString`"
  - "Explain that `Buffer` is a `Uint8Array`, so it works with web-standard byte APIs"
  - "Let the `BufferEncoding` union catch a mistyped encoding at compile time"
  - "Consume a readable stream with a `for await` loop"
sources:
  - title: "Node.js: Buffer"
    url: https://nodejs.org/api/buffer.html
  - title: "Node.js: Stream"
    url: https://nodejs.org/api/stream.html
  - title: "MDN: Uint8Array"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Uint8Array
resources:
  - title: "MDN: TextDecoder"
    url: https://developer.mozilla.org/en-US/docs/Web/API/TextDecoder
    kind: reference
    note: "The cross-runtime way to turn bytes into text — it works the same in Node and the browser, unlike `Buffer`, which is Node-only."
  - title: "Node.js: Web Streams API"
    url: https://nodejs.org/api/webstreams.html
    kind: reference
    note: "The standardized stream type Node shares with browsers, once you move past Node's own `Readable`."
---

## A Buffer is bytes

A string is text; a `Buffer` is raw bytes. When you read a file without an encoding, send data over a socket, or hash something, you are holding a Buffer. Build one from a string and the encoding you want its bytes in:

```console runnable
$ mkdir -p ~/lab/typing-node/bytes

$ cd ~/lab/typing-node/bytes

$ npm install --save-dev @types/node
```

```console runnable
$ cat > bytes.ts <<'EOF'
const buf = Buffer.from("TS", "utf8")
console.log("bytes:", buf.length)
console.log("hex:", buf.toString("hex"))
console.log("base64:", buf.toString("base64"))
console.log("back to text:", buf.toString("utf8"))
console.log("is Uint8Array:", buf instanceof Uint8Array)
EOF

$ node bytes.ts
bytes: 2
hex: 5453
base64: VFM=
back to text: TS
is Uint8Array: true
```

The two characters `TS` are two bytes. `toString("hex")` shows them as `5453` — `0x54` is `T`, `0x53` is `S`. `toString("base64")` is the same two bytes in base64, and `toString("utf8")` decodes them back to the original text. The last line is the important one for types: `buf instanceof Uint8Array` is `true`, because `Buffer` is a *subclass* of the web-standard `Uint8Array`. That is why a Buffer slots into any API typed for `Uint8Array`, in Node or in the browser.

## The encoding name is a type, not a free string

`toString` and `Buffer.from` do not take just any string for the encoding — they take a `BufferEncoding`, a union of the names Node actually supports (`"utf8"`, `"hex"`, `"base64"`, `"ascii"`, and a handful more). Mistype one and the compiler stops you before Node ever throws:

```console runnable
$ cat > badenc.ts <<'EOF'
const buf = Buffer.from("TS", "utf8")
console.log(buf.toString("utf-99"))
EOF

$ tsc --noEmit --types node badenc.ts
badenc.ts(2,26): error TS2345: Argument of type '"utf-99"' is not assignable to parameter of type 'BufferEncoding | undefined'.
```

`TS2345` says `"utf-99"` is not one of the allowed encodings. This is a string literal union doing exactly what it did back in the unions module, now guarding a real Node API: the set of valid encodings is finite and known, so the type lists them, and a typo is a red squiggle instead of a runtime `ERR_UNKNOWN_ENCODING`. Fix the name to `"utf8"` and it compiles.

```quiz
id: bs-buffer-uint8
question: "The line `buf instanceof Uint8Array` prints `true`. Why does that matter for typing?"
options:
  - text: "`Buffer` is a subclass of `Uint8Array`, so a Buffer is accepted anywhere a `Uint8Array` is expected — including web-standard byte APIs"
    correct: true
  - "It means a Buffer and a string are the same type"
  - "It means `Buffer` only exists in the browser"
  - "It means the data was corrupted"
explain: "Node's `Buffer` extends the standard `Uint8Array`. Structurally and nominally it *is* a `Uint8Array`, so it satisfies any parameter typed `Uint8Array`, which is how Node data flows into web-standard APIs like `TextDecoder` or `crypto`."
```

## Streams arrive in pieces

A file small enough to hold in memory you can read in one call. Larger data — a big download, a request body, a child process's output — arrives in *chunks* over time, and that is a **stream**. A Node `Readable` is an async iterable, so you consume it with the same `for await` loop you learned for [[async-iterators-and-streams]]. Because that loop uses top-level `await`, give the file the `.mts` extension:

```console runnable
$ cat > collect.mts <<'EOF'
import { Readable } from "node:stream"

const stream: Readable = Readable.from(["one ", "two ", "three"])

let out = ""
for await (const chunk of stream) {
  out += chunk
}
console.log("collected:", out)
console.log("length:", out.length)
EOF

$ node collect.mts
collected: one two three
length: 13
```

`Readable.from(["one ", "two ", "three"])` makes a stream that yields those three strings in order — standing in for data that would really trickle in from a file or a socket. The `for await` loop pulls one chunk at a time and the loop body runs once per chunk; here it concatenates them into `"one two three"`, whose length is 13. The type annotation `stream: Readable` documents what you are iterating, and the compiler knows a `Readable` is async-iterable, so the loop type-checks. Real streams deliver `Buffer` chunks unless you set an encoding — same loop, you just decode each chunk or collect them.

```quiz
id: bs-stream-forawait
question: "How do you read every chunk of a Node `Readable` stream in modern TypeScript?"
options:
  - text: "A `for await (const chunk of stream)` loop — a `Readable` is an async iterable"
    correct: true
  - "A plain `for (const chunk of stream)` loop, with no `await`"
  - "Call `stream.readAll()` once"
  - "Index it like an array: `stream[0]`, `stream[1]`"
explain: "A Node `Readable` implements the async-iterator protocol, so `for await ... of` is the idiomatic way to consume it: the loop awaits each chunk as it arrives. A plain `for...of` does not await, and streams have no indexed access."
```

```mistakes
- **Treating a `Buffer` as a string.** A Buffer is bytes; call `.toString(encoding)` to get text. Logging a Buffer directly prints `<Buffer 54 53>`, not `TS`.
- **Passing a made-up encoding name.** Only `BufferEncoding` members work. The compiler rejects the rest; trust it instead of guessing names like `"utf-8"` vs `"utf8"` (both are accepted, but `"utf-99"` is not).
- **Using a plain `for...of` on a stream.** A `Readable` is *async*-iterable. Without `await`, you iterate the iterator object, not its data. Use `for await`.
- **Forgetting `.mts` for top-level `await`.** The stream loop needs it. In a plain `.ts` file the compiler rejects top-level `await` (`TS1309`).
```

## Practice

```task
id: bs-encode-decode
title: Round-trip through base64
goal: |
  Work in `~/lab/typing-node/bytes-practice`. Write `b64.ts` that takes the text `hi there`, encodes it to base64, prints the base64 string, then decodes that base64 back to text and prints it. Expected output:

  ```
  encoded: aGkgdGhlcmU=
  decoded: hi there
  ```

  Build a Buffer from the text with `"utf8"`, use `toString("base64")` to encode, and build a second Buffer from the base64 string with `"base64"` to decode.
setup: |
  mkdir -p /home/learner/lab/typing-node/bytes-practice
  cd /home/learner/lab/typing-node/bytes-practice
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - '`Buffer.from("hi there", "utf8").toString("base64")` gives the encoded string.'
  - 'To decode, `Buffer.from(encoded, "base64").toString("utf8")`.'
  - 'Print `encoded:` and `decoded:` followed by each value.'
checks:
  - name: It type-checks against the Node types
    run: cd /home/learner/lab/typing-node/bytes-practice && tsc --noEmit --types node b64.ts && echo ok
    expect: ok
  - name: It round-trips the text
    run: cd /home/learner/lab/typing-node/bytes-practice && node b64.ts
    expect: |
      encoded: aGkgdGhlcmU=
      decoded: hi there
solution: |
  cd ~/lab/typing-node/bytes-practice
  npm install --save-dev @types/node
  cat > b64.ts <<'EOF'
  const encoded = Buffer.from("hi there", "utf8").toString("base64")
  console.log("encoded:", encoded)
  const decoded = Buffer.from(encoded, "base64").toString("utf8")
  console.log("decoded:", decoded)
  EOF
  tsc --noEmit --types node b64.ts && echo ok
  node b64.ts
```

```task
id: bs-count-chunks
title: Collect a stream
goal: |
  Still in `~/lab/typing-node/bytes-practice`, write `count.mts` that makes a readable stream from the array `["a", "b", "c", "d"]`, consumes it with a `for await` loop, and prints how many chunks it saw and the joined result:

  ```
  chunks: 4
  joined: abcd
  ```
setup: |
  mkdir -p /home/learner/lab/typing-node/bytes-practice
hints:
  - 'Import `Readable` from `node:stream` and use `Readable.from([...])`.'
  - 'Keep a counter and a string; update both inside `for await (const chunk of stream)`.'
  - 'The file must be `.mts` so top-level `await` works.'
checks:
  - name: It collects every chunk
    run: cd /home/learner/lab/typing-node/bytes-practice && node count.mts
    expect: |
      chunks: 4
      joined: abcd
solution: |
  cd ~/lab/typing-node/bytes-practice
  cat > count.mts <<'EOF'
  import { Readable } from "node:stream"
  const stream = Readable.from(["a", "b", "c", "d"])
  let n = 0
  let joined = ""
  for await (const chunk of stream) {
    n += 1
    joined += chunk
  }
  console.log("chunks:", n)
  console.log("joined:", joined)
  EOF
  node count.mts
```
