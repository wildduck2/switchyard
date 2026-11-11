---
id: node-streams
title: "Node streams"
summary: "Node's own `stream` module predates web streams and is what the Node ecosystem is built on — files, sockets, HTTP bodies and `zlib` are all Node streams. The good news is that a Node `Readable` is async-iterable, so everything from the last three lessons applies: this lesson reads a `Readable` with `for await...of`, then composes a `Readable`, a `Transform` and a `Writable` with `stream.pipeline` from `node:stream/promises`, the promise-returning composer that wires stages together and reports completion or the first error."
minutes: 27
objectives:
  - "Create a Node `Readable` and consume it with `for await...of`"
  - "Explain `objectMode` and why a value stream needs it"
  - "Compose a `Readable`, `Transform` and `Writable` with `stream.pipeline`"
  - "Use the promise form of `pipeline` from `node:stream/promises`"
  - "Relate Node streams to the web streams of the previous lesson"
sources:
  - title: "Node.js: Stream"
    url: https://nodejs.org/api/stream.html
  - title: "Node.js: stream.pipeline()"
    url: https://nodejs.org/api/stream.html#streampipelinesource-transforms-destination-callback
  - title: "Node.js: Readable Streams"
    url: https://nodejs.org/api/stream.html#readable-streams
resources:
  - title: "Node.js: stream/promises API"
    url: https://nodejs.org/api/stream.html#streampromisespipelinesource-transforms-destination-options
    kind: reference
    note: "The promise-returning `pipeline` this lesson uses. It resolves when the whole chain finishes and rejects on the first stage's error, destroying the rest."
  - title: "Node.js: Readable.from()"
    url: https://nodejs.org/api/stream.html#streamreadablefromiterable-options
    kind: docs
    note: "Turns any iterable or async iterable into a Node `Readable` — the bridge that lets a generator feed a Node stream pipeline."
  - title: "Node.js: Object mode"
    url: https://nodejs.org/api/stream.html#object-mode
    kind: docs
    note: "Why a stream carrying values other than bytes or strings needs `objectMode: true`, and how it changes what chunks the stream accepts."
---

## Node had streams first

Web streams (the last lesson) are the newer, cross-platform API. But Node has carried its **own** stream module since its earliest days, and the whole Node ecosystem is built on it: `fs.createReadStream`, a TCP socket, an HTTP request and response, and `zlib` compressors are all Node streams. You cannot avoid them, and you do not need to — a Node `Readable` is **async-iterable**, so the `for await...of` you already know reads one directly.

`Readable.from(iterable)` turns any iterable or async iterable into a Node `Readable`. Here it wraps an array, and `for await` reads the chunks:

```console runnable
$ cd ~/lab/async-iterators-and-streams

$ cat > nodestream.ts <<'EOF'
import { Readable } from "node:stream"

async function main() {
  const readable = Readable.from(["a", "b", "c"])
  for await (const chunk of readable) {
    console.log("chunk", chunk)
  }
}

main()
EOF

$ node nodestream.ts
chunk a
chunk b
chunk c
```

The `node:stream` specifier is the explicit way to import a built-in module — the `node:` prefix says "this is a core module, not a package named `stream`." `Readable.from(["a", "b", "c"])` builds a stream whose chunks are the array's elements, and because a `Readable` implements `[Symbol.asyncIterator]`, `for await (const chunk of readable)` consumes it exactly as it consumed a web `ReadableStream`. One async-iteration protocol, two stream libraries.

## Object mode

By default a Node stream carries **bytes** — `Buffer` or string chunks, the byte-oriented world of files and sockets. To carry arbitrary *values* (a stream of objects, numbers, parsed records) a stream must be in **object mode**, set with `objectMode: true`. `Readable.from` turns it on for you; a hand-built `Transform` or `Writable` that passes values rather than bytes must set it explicitly, or the stream will try to coerce each chunk to a `Buffer` and throw.

## Composing with pipeline

The robust way to connect Node stages is **`stream.pipeline`**. It wires a source through any number of transforms into a destination, propagates errors, and destroys every stage if one fails — avoiding the leaks that manual `.pipe()` chains are prone to. Its promise form lives in `node:stream/promises` and resolves when the whole chain has finished:

```console runnable
$ cat > pipeline.ts <<'EOF'
import { Readable, Transform, Writable } from "node:stream"
import { pipeline } from "node:stream/promises"

async function main() {
  const source = Readable.from(["duck", "goose"])
  const shout = new Transform({
    objectMode: true,
    transform(chunk, _enc, cb) {
      cb(null, String(chunk).toUpperCase())
    },
  })
  const sink = new Writable({
    objectMode: true,
    write(chunk, _enc, cb) {
      console.log("wrote", chunk)
      cb()
    },
  })
  await pipeline(source, shout, sink)
  console.log("piped")
}

main()
EOF

$ node pipeline.ts
wrote DUCK
wrote GOOSE
piped
```

Three stages. `source` is a `Readable` over two strings. `shout` is a `Transform` in object mode whose `transform(chunk, _enc, cb)` calls `cb(null, result)` — the Node callback convention, first argument the error (none) and second the transformed chunk. `sink` is a `Writable` in object mode whose `write(chunk, _enc, cb)` logs the chunk and calls `cb()` to signal it is ready for the next. `pipeline(source, shout, sink)` connects them and returns a promise; `await` it, and `piped` prints once every chunk has flowed through and the sink has finished. Both the transform and the sink set `objectMode: true` because they move strings-as-values, not raw bytes.

```quiz
id: ns-pipeline
question: "Why use `stream.pipeline` instead of chaining `.pipe()` calls by hand?"
options:
  - text: "It propagates errors and destroys every stage if one fails, and its promise form reports when the whole chain finishes"
    correct: true
  - "It is the only way to connect a Node `Readable` to a `Writable`"
  - "It converts Node streams into web streams automatically"
  - "It removes the need for `objectMode` on value streams"
explain: "`pipeline` exists to fix the error-handling holes in manual `.pipe()` chains: one stage's failure tears down the rest, and the `node:stream/promises` form gives you a promise that resolves on completion or rejects on the first error. `objectMode` is still your responsibility per stage."
```

```quiz
id: ns-object-mode
question: "A hand-built `Transform` passes string *values* (not byte buffers) and is missing `objectMode: true`. What goes wrong?"
options:
  - text: "The stream treats chunks as bytes and tries to coerce each value to a `Buffer`, which fails for a non-buffer value"
    correct: true
  - "Nothing — `objectMode` is always inferred"
  - "The transform runs but silently drops every chunk"
  - "It throws `TS2504` at compile time"
explain: "Without `objectMode`, a Node stream is byte-oriented and expects `Buffer`/string chunks. Pushing arbitrary values through it makes it attempt a `Buffer` coercion that throws at runtime. `Readable.from` sets object mode for you; hand-built stages must opt in."
```

```mistakes
- **Importing `"stream"` without the `node:` prefix.** `import { Readable } from "node:stream"` is the explicit, unambiguous core-module specifier. Plain `"stream"` still resolves but the `node:` form is the current convention and cannot be shadowed by a package.
- **Forgetting to call the callback.** A `Transform`'s or `Writable`'s `cb()` (or `callback()`) must be called once per chunk — it is how the stream learns the stage is done and backpressure is honored. Miss it and the stream stalls after one chunk.
- **Dropping `objectMode` on a value stream.** A hand-built stage that carries non-byte values needs `objectMode: true` on every such stage, or it tries to turn each value into a `Buffer` and throws.
- **Using the callback `pipeline` when you want a promise.** `pipeline` from `node:stream` takes a final callback; the one from `node:stream/promises` returns a promise to `await`. Import from the right module for the style you want.
```

## Practice

```task
id: ns-read-node
title: Read a Node Readable
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `fromarr.ts` that imports `Readable` from `node:stream`, builds a stream with `Readable.from(["x", "y", "z"])`, and consumes it with `for await...of`, printing `item <chunk>` for each:

  ```
  item x
  item y
  item z
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Import with `import { Readable } from "node:stream"`.'
  - '`Readable.from([...])` builds the stream; it is async-iterable.'
  - 'Loop with `for await (const chunk of readable)` inside an `async function`.'
checks:
  - name: It reads each item from the Node stream
    run: cd /home/learner/lab/async-iterators-and-streams && node fromarr.ts
    expect: |
      item x
      item y
      item z
  - name: It imports from node:stream
    run: cd /home/learner/lab/async-iterators-and-streams && grep -qE 'node:stream' fromarr.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-iterators-and-streams
  cat > fromarr.ts <<'EOF'
  import { Readable } from "node:stream"

  async function main() {
    const readable = Readable.from(["x", "y", "z"])
    for await (const chunk of readable) {
      console.log("item", chunk)
    }
  }

  main()
  EOF
  node fromarr.ts
```

```task
id: ns-pipeline-build
title: Compose a pipeline
goal: |
  Still in `~/lab/async-iterators-and-streams`, write `compose.ts` that imports `Readable`, `Transform`, `Writable` from `node:stream` and `pipeline` from `node:stream/promises`. Build a `Readable.from(["one", "two"])`, a `Transform` in object mode that prefixes each chunk with `"got-"`, and a `Writable` in object mode whose `write` logs the chunk. Run them through `pipeline` and print `done` after:

  ```
  got-one
  got-two
  done
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Both the `Transform` and the `Writable` need `objectMode: true`.'
  - 'The transform does `cb(null, "got-" + String(chunk))`; the sink does `console.log(chunk)` then `cb()`.'
  - '`await pipeline(source, transform, sink)` then print `done`.'
checks:
  - name: The pipeline prefixes and writes each chunk, then finishes
    run: cd /home/learner/lab/async-iterators-and-streams && node compose.ts
    expect: |
      got-one
      got-two
      done
  - name: It uses pipeline from node:stream/promises
    run: cd /home/learner/lab/async-iterators-and-streams && grep -qE 'node:stream/promises' compose.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-iterators-and-streams
  cat > compose.ts <<'EOF'
  import { Readable, Transform, Writable } from "node:stream"
  import { pipeline } from "node:stream/promises"

  async function main() {
    const source = Readable.from(["one", "two"])
    const prefix = new Transform({
      objectMode: true,
      transform(chunk, _enc, cb) {
        cb(null, "got-" + String(chunk))
      },
    })
    const sink = new Writable({
      objectMode: true,
      write(chunk, _enc, cb) {
        console.log(chunk)
        cb()
      },
    })
    await pipeline(source, prefix, sink)
    console.log("done")
  }

  main()
  EOF
  node compose.ts
```
