---
id: node-streams
title: "Node streams"
summary: "Node has its own `stream` module, older than web streams, and most of the Node ecosystem is built on it. Files, sockets, HTTP bodies and `zlib` are all Node streams. A Node `Readable` is async-iterable, so the last three lessons apply to it too. This lesson reads a `Readable` with `for await...of` and shows what `objectMode` changes. It then connects a `Readable`, a `Transform` and a `Writable` with the `pipeline` function from `node:stream/promises`, which returns a promise that settles when the whole chain finishes or a stage fails."
minutes: 27
objectives:
  - "Create a Node `Readable` and consume it with `for await...of`"
  - "Explain what `objectMode` changes and when a stream needs it"
  - "Connect a `Readable`, a `Transform` and a `Writable` with `stream.pipeline`"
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
  - title: "Node.js: Streams Promises API (stream.pipeline())"
    url: https://nodejs.org/api/stream.html#streampipelinesource-transforms-destination-options
    kind: reference
    note: "The `pipeline` function that returns a promise, which this lesson uses. The promise resolves when the whole chain finishes and rejects on the first error from any stage, and `pipeline` destroys the other stages."
  - title: "Node.js: Readable.from()"
    url: https://nodejs.org/api/stream.html#streamreadablefromiterable-options
    kind: docs
    note: "Turns any iterable or async iterable into a Node `Readable`, so a generator can feed a Node stream pipeline. It turns on object mode by default."
  - title: "Node.js: Object Mode"
    url: https://nodejs.org/api/stream.html#object-mode
    kind: docs
    note: "Why a stream that carries values other than strings, `Buffer` objects and typed arrays needs `objectMode: true`, and how it changes the chunks that the stream accepts."
---

## Node had streams first

Web streams, which the last lesson covered, are the newer API that works on every platform. Node has had its own stream module since its early versions, and most of the Node ecosystem is built on it. A file read with `fs.createReadStream`, a TCP socket, the `zlib` compressors and the request and response of an HTTP server are all Node streams, so Node code meets them often. A Node `Readable` is async-iterable, so `for await...of` reads one directly.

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
(node:32594) [MODULE_TYPELESS_PACKAGE_JSON] Warning: Module type of file:///home/learner/lab/async-iterators-and-streams/nodestream.ts is not specified and it doesn't parse as CommonJS.
Reparsing as ES module because module syntax was detected. This incurs a performance overhead.
To eliminate this warning, add "type": "module" to /home/learner/lab/package.json.
(Use `node --trace-warnings ...` to show where the warning was created)
chunk a
chunk b
chunk c
```

The first four lines are a warning that Node writes to stderr, and the program prints the three `chunk` lines. The `package.json` in `~/lab` has no `type` field, and the `import` line is not valid CommonJS, so Node runs the file again as an ES module and warns that the second parse costs time. A `"type": "module"` field in that `package.json` would remove the warning, and [[typing-node]] covers that field.

The `node:` prefix in `node:stream` marks the import as a module built into Node, not a package from npm. `Readable.from(["a", "b", "c"])` builds a stream whose chunks are the elements of the array. A `Readable` has a `[Symbol.asyncIterator]` method, so `for await (const chunk of readable)` consumes it in the same way that it consumed a web `ReadableStream`. The two stream libraries share one async iteration protocol.

## Object mode

By default a Node stream carries bytes. Its chunks are `Buffer` objects, strings or typed arrays, as they are for files and sockets. A stream that carries other values, such as numbers, objects or parsed records, must be in *object mode*, set with `objectMode: true`. `Readable.from` turns object mode on for you. A `Writable` or `Transform` that you build yourself starts in byte mode, and you can see what that does to string chunks:

```console runnable
$ cat > bytemode.ts <<'EOF'
import { Readable, Writable } from "node:stream"
import { pipeline } from "node:stream/promises"

async function main() {
  const sink = new Writable({
    write(chunk, _enc, cb) {
      console.log("wrote", chunk)
      cb()
    },
  })
  await pipeline(Readable.from(["duck", "goose"]), sink)
  console.log("piped")
}

main()
EOF

$ node bytemode.ts 2>/dev/null
wrote <Buffer 64 75 63 6b>
wrote <Buffer 67 6f 6f 73 65>
piped
```

`2>/dev/null` hides the module type warning, so only the output of the program shows. The sink has no `objectMode`, so it converts each string chunk to a `Buffer` before `write` sees it. `<Buffer 64 75 63 6b>` is the four bytes of `duck` in hexadecimal, `64` for `d`, `75` for `u`, `63` for `c` and `6b` for `k`. A number is not a valid chunk for a byte stream at all. Fed `Readable.from([1, 2])`, the same sink makes `pipeline` reject with `The "chunk" argument must be of type string or an instance of Buffer, TypedArray, or DataView. Received type number (1)`. With `objectMode: true`, the sink receives each value unchanged.

## Composing with pipeline

The safe way to connect Node stages is `stream.pipeline`. It connects a source through any number of transforms to a destination and passes errors along. If one stage fails, it destroys every stage, which avoids the leaks that chains of manual `.pipe()` calls are prone to. Its promise form is exported from `node:stream/promises` and resolves when the whole chain has finished:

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
(node:32596) [MODULE_TYPELESS_PACKAGE_JSON] Warning: Module type of file:///home/learner/lab/async-iterators-and-streams/pipeline.ts is not specified and it doesn't parse as CommonJS.
Reparsing as ES module because module syntax was detected. This incurs a performance overhead.
To eliminate this warning, add "type": "module" to /home/learner/lab/package.json.
(Use `node --trace-warnings ...` to show where the warning was created)
wrote DUCK
wrote GOOSE
piped
```

The first four lines are the same warning, and the program prints the last three. The pipeline has three stages:

- `source` is a `Readable` over two strings.
- `shout` is a `Transform` in object mode. Its `transform(chunk, _enc, cb)` calls `cb(null, result)`, which follows the Node callback convention. The first argument is the error, `null` here, and the second is the transformed chunk.
- `sink` is a `Writable` in object mode. Its `write(chunk, _enc, cb)` prints the chunk and calls `cb()` to signal that it is ready for the next one.

`pipeline(source, shout, sink)` connects them and returns a promise. The `await` waits for that promise, so `piped` prints after every chunk has passed through and the sink has finished. The transform and the sink both set `objectMode: true`, so the strings pass through as strings and are not converted to `Buffer` objects.

```quiz
id: ns-pipeline
question: "Why use `stream.pipeline` instead of chaining `.pipe()` calls by hand?"
options:
  - text: "It handles errors for the whole chain, because it destroys every stage when one fails and its promise reports the result"
    correct: true
  - "It is the only way to connect a Node `Readable` to a `Writable`, because `.pipe()` works only between web streams"
  - "It converts Node streams into web streams, because `pipeline` runs on the web streams API"
  - "It removes the need for `objectMode`, because `pipeline` converts each chunk to the right type"
explain: "`pipeline` closes the gaps in error handling that manual `.pipe()` chains have. A failure in one stage destroys the rest, and the form from `node:stream/promises` returns a promise that resolves on completion or rejects on the first error. Each stage still sets its own `objectMode`."
```

```quiz
id: ns-object-mode
question: "A hand-built `Writable` has no `objectMode: true`, and `Readable.from([\"duck\"])` is piped into it. What does its `write` method receive?"
options:
  - text: "A `Buffer` with the bytes of `duck`, because a stream in byte mode converts each string chunk to a `Buffer`"
    correct: true
  - "The string `duck`, because the stream takes its mode from the source"
  - "Nothing, because the stream drops every chunk that is not a `Buffer`"
  - "Nothing, because the compiler reports `TS2504` for the mismatched chunk type"
explain: "Without `objectMode`, a Node stream works in bytes and converts each string chunk to a `Buffer` before `write` sees it. A chunk that is not a string, a `Buffer` or a typed array, such as a number, makes the stream throw instead. `Readable.from` sets object mode for you, and stages that you build yourself must set it."
```

```mistakes
- **Importing `"stream"` without the `node:` prefix.** Plain `"stream"` still works in Node, but the `node:` prefix states that the module is built in. Some newer built-in modules, such as `node:test`, are available only with the prefix.
- **Forgetting to call the callback.** The `transform` method of a `Transform` and the `write` method of a `Writable` must call their callback once per chunk. The callback tells the stream that the stage has finished with the chunk and can take the next one. Without it the stream stops after the first chunk and the `pipeline` promise never settles. Node then exits once nothing else is pending, without running the code after the `await`.
- **Leaving out `objectMode` on a stream of values.** A stage that you build yourself and that carries values other than bytes needs `objectMode: true`. Without it, string chunks arrive as `Buffer` objects and other values throw.
- **Using the callback `pipeline` when you want a promise.** The `pipeline` from `node:stream` takes a final callback, and the one from `node:stream/promises` returns a promise to `await`. Import from the module that matches the style you want.
```

## Practice

```task
id: ns-read-node
title: Read a Node Readable
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `fromarr.ts` with three parts, in this order:

  - An import of `Readable` from `node:stream`.
  - An `async function` that builds a stream with `Readable.from(["x", "y", "z"])`, loops over it with `for await...of` and prints `item` and the chunk for each one.
  - A call to that function.

  A second check looks for `node:stream` in `fromarr.ts`. The checks compare only standard output, so the module type warning does not count. The output of `node fromarr.ts` must be exactly:

  ```
  item x
  item y
  item z
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Import with `import { Readable } from "node:stream"`.'
  - '`Readable.from([...])` builds the stream, and the stream is async-iterable.'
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
  Work in `~/lab/async-iterators-and-streams`. Write `compose.ts` that imports `Readable`, `Transform` and `Writable` from `node:stream` and `pipeline` from `node:stream/promises`. Add an `async function` that does four things, in this order, and a call to that function:

  - Build `Readable.from(["one", "two"])`.
  - Build a `Transform` in object mode that adds `"got-"` to the start of each chunk.
  - Build a `Writable` in object mode whose `write` prints the chunk.
  - Run the three through `pipeline`, await it and then print `done`.

  A second check looks for `node:stream/promises` in `compose.ts`. The output of `node compose.ts` must be exactly:

  ```
  got-one
  got-two
  done
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Both the `Transform` and the `Writable` need `objectMode: true`.'
  - 'The transform calls `cb(null, "got-" + String(chunk))`, and the sink calls `console.log(chunk)` and then `cb()`.'
  - 'Write `await pipeline(source, transform, sink)`, and then print `done`.'
checks:
  - name: The pipeline prefixes and writes each chunk and then finishes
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
