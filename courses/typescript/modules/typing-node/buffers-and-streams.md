---
id: buffers-and-streams
title: "Buffers and streams"
summary: "Node handles raw binary data with `Buffer`, a typed subclass of the web-standard `Uint8Array`, and handles data that arrives in pieces with streams, which you read with a `for await` loop. This lesson builds a Buffer from text and converts it to and from hex and base64. It lets the compiler reject a mistyped encoding name through the `BufferEncoding` union, and then collects a readable stream chunk by chunk, with the same async iteration that you already know, applied to I/O."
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
    note: "The way to turn bytes into text that works in every runtime. It behaves the same in Node and the browser, unlike `Buffer`, which exists only in Node."
  - title: "Node.js: Web Streams API"
    url: https://nodejs.org/api/webstreams.html
    kind: reference
    note: "The standard stream type that Node shares with browsers, for when you move past the `Readable` of Node."
---

## A Buffer is bytes

A string is text, and a `Buffer` is raw bytes. When you read a file without an encoding, send data over a socket or hash something, you are holding a Buffer. Build one from a string and the encoding that you want its bytes in:

```console runnable
$ mkdir -p ~/lab/typing-node/bytes

$ cd ~/lab/typing-node/bytes

$ npm install --save-dev @types/node
```

As in the earlier lessons, npm installs `@types/node` into `~/lab`, or reports that it is `up to date` when an earlier lesson already installed it.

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

The two characters `TS` are two bytes, so `bytes` is `2`. `toString("hex")` shows them as `5453`, where `0x54` is `T` and `0x53` is `S`. `toString("base64")` gives the same two bytes in base64, `VFM=`, and `toString("utf8")` decodes them back to the original text. The last line matters most for types. `buf instanceof Uint8Array` is `true`, because `Buffer` is a subclass of the web-standard `Uint8Array`. That is why a Buffer fits any API typed for `Uint8Array`, in Node or in the browser.

## The encoding name is a type, not a free string

`toString` and `Buffer.from` do not take any string for the encoding. They take a `BufferEncoding`, a union of the names that Node supports, such as `"utf8"`, `"hex"`, `"base64"`, `"ascii"` and a handful more. Mistype one, and the compiler stops you before Node throws:

```console runnable
$ cat > badenc.ts <<'EOF'
const buf = Buffer.from("TS", "utf8")
console.log(buf.toString("utf-99"))
EOF

$ tsc --noEmit --types node badenc.ts
badenc.ts(2,26): error TS2345: Argument of type '"utf-99"' is not assignable to parameter of type 'BufferEncoding | undefined'.
```

The error at (2,26) points at the `"utf-99"` argument. `TS2345` says that `"utf-99"` is not one of the allowed encodings, and the parameter type includes `undefined` because the encoding argument is optional. This is a union of string literals doing what [[unions-and-literals]] showed, now guarding a real Node API. The set of valid encodings is finite and known, so the type lists them. A typo is an error in your editor instead of `TypeError [ERR_UNKNOWN_ENCODING]: Unknown encoding: utf-99` at runtime. Change the name to `"utf8"`, and it compiles.

```quiz
id: bs-buffer-uint8
question: "The line `buf instanceof Uint8Array` prints `true`. Why does that matter for typing?"
options:
  - text: "Compatibility, because a Buffer is accepted anywhere that a `Uint8Array` is expected"
    correct: true
  - "Equality, because a Buffer and a string are then the same type"
  - "Location, because `Buffer` then exists only in the browser"
  - "Corruption, because the data was damaged"
explain: "The `Buffer` of Node extends the standard `Uint8Array`, so it satisfies any parameter typed `Uint8Array`. That is how Node data flows into web-standard APIs such as `TextDecoder` or `crypto`."
```

## Streams arrive in pieces

You can read a file that is small enough to hold in memory in one call. Larger data, such as a big download, a request body or the output of a child process, arrives in chunks over time, and that is a *stream*. A Node `Readable` is an async iterable, so you consume it with the same `for await` loop that [[async-iterators-and-streams]] covers. That loop uses top-level `await`, so give the file the `.mts` extension:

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

`Readable.from(["one ", "two ", "three"])` makes a stream that yields those three strings in order. It stands in for data that a real program would get bit by bit from a file or a socket. The `for await` loop pulls one chunk at a time, and the loop body runs once per chunk. Here it concatenates them into `"one two three"`, whose length is 13. The annotation `stream: Readable` documents what you are iterating, and the compiler knows that a `Readable` is async-iterable, so the loop type-checks. The `chunk` itself is typed `any`, because a `Readable` can carry any value, so convert or check it before you rely on its type. Real byte streams deliver `Buffer` chunks unless you set an encoding. The loop is the same, and you decode each chunk or collect them.

```quiz
id: bs-stream-forawait
question: "How do you read every chunk of a Node `Readable` stream in modern TypeScript?"
options:
  - text: "With `for await (const chunk of stream)`, because a `Readable` is an async iterable"
    correct: true
  - "With a plain `for...of`, because a stream is an ordinary iterable"
  - "With `stream.readAll()`, because it returns every chunk at once"
  - "With an index such as `stream[0]`, because a stream is an array"
explain: "A Node `Readable` implements the async iterator protocol, so `for await ... of` is the idiomatic way to consume it, and the loop awaits each chunk as it arrives. A plain `for...of` is rejected with `TS2488`, because a `Readable` has no `[Symbol.iterator]`, and streams have no indexed access."
```

```mistakes
- **Treating a `Buffer` as a string.** A Buffer is bytes, so call `.toString(encoding)` to get text. Logging a Buffer directly prints `<Buffer 54 53>`, not `TS`.
- **Passing a made-up encoding name.** Only members of `BufferEncoding` work, and the compiler rejects the rest. Trust it instead of guessing. `"utf-8"` and `"utf8"` are both accepted, but `"utf-99"` is not.
- **Using a plain `for...of` on a stream.** A `Readable` is async-iterable but not iterable, so a plain `for...of` is error `TS2488`, and at runtime it throws `TypeError: stream is not iterable`. Use `for await`.
- **Forgetting `.mts` for top-level `await`.** The stream loop needs it. With `--module nodenext`, the compiler treats a plain `.ts` file with no `type` field as CommonJS and rejects top-level `await` with `TS1309`.
```

## Practice

```task
id: bs-encode-decode
title: Round-trip through base64
goal: |
  Work in `~/lab/typing-node/bytes-practice`. Write `b64.ts` that encodes the text `hi there` to base64 and prints the result, and then decodes that base64 back to text and prints it. Build a Buffer from the text with `"utf8"`, and use `toString("base64")` to encode. Build a second Buffer from the base64 string with `"base64"` to decode.

  One check runs `tsc --noEmit --types node b64.ts`, which must report no errors. Another runs `node b64.ts`, which must print exactly:

  ```
  encoded: aGkgdGhlcmU=
  decoded: hi there
  ```
setup: |
  mkdir -p /home/learner/lab/typing-node/bytes-practice
  cd /home/learner/lab/typing-node/bytes-practice
  npm install --save-dev --no-fund --no-audit @types/node >/dev/null 2>&1
hints:
  - '`Buffer.from("hi there", "utf8").toString("base64")` gives the encoded string.'
  - 'To decode, call `Buffer.from(encoded, "base64").toString("utf8")`.'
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
  Work in `~/lab/typing-node/bytes-practice`. Write `count.mts` that makes a readable stream from the array `["a", "b", "c", "d"]`, consumes it with a `for await` loop and prints how many chunks it saw and the joined result.

  One check runs `node count.mts`, which must print exactly:

  ```
  chunks: 4
  joined: abcd
  ```
setup: |
  mkdir -p /home/learner/lab/typing-node/bytes-practice
hints:
  - 'Import `Readable` from `node:stream` and use `Readable.from([...])`.'
  - 'Keep a counter and a string, and update both inside `for await (const chunk of stream)`.'
  - 'The file must be `.mts`, so that top-level `await` works.'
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
