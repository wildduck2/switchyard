---
id: web-streams
title: "Web streams"
summary: "The WHATWG Streams API — `ReadableStream`, `WritableStream`, `TransformStream` — is the platform's built-in async-iteration machinery, and the same one runs in browsers, Node and Deno. This lesson reads a `ReadableStream<number>` two ways, first with `for await...of` and then with the lower-level `getReader()` and `read()` loop, then wires a source through a `TransformStream` into a `WritableStream` with `pipeThrough` and `pipeTo` — watching the typed generics carry the element type from one end of the pipe to the other."
minutes: 28
objectives:
  - "Construct a `ReadableStream<T>` with an underlying source and `controller.enqueue`"
  - "Consume a readable stream with `for await...of`"
  - "Read a stream at the low level with `getReader()` and `read()`"
  - "Pipe a source through a `TransformStream` into a `WritableStream`"
  - "Read how the stream generics type each stage of a pipe"
sources:
  - title: "MDN: Streams API concepts"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Streams_API/Concepts
  - title: "MDN: ReadableStream"
    url: https://developer.mozilla.org/en-US/docs/Web/API/ReadableStream
  - title: "MDN: Using readable streams"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Streams_API/Using_readable_streams
resources:
  - title: "MDN: TransformStream"
    url: https://developer.mozilla.org/en-US/docs/Web/API/TransformStream
    kind: reference
    note: "The two-ended stream a `pipeThrough` runs data across: a writable side in, a readable side out, with a `transform` that maps each chunk."
  - title: "MDN: WritableStream"
    url: https://developer.mozilla.org/en-US/docs/Web/API/WritableStream
    kind: reference
    note: "The sink end of a pipe. Its `write` method is called once per chunk, and `pipeTo` returns a promise that settles when the whole stream has drained into it."
  - title: "WHATWG Streams Standard"
    url: https://streams.spec.whatwg.org/
    kind: docs
    note: "The specification behind every stream type in this lesson, shared by browsers and Node. The source of the backpressure model the next lesson builds on."
---

## The platform's own async iterable

The last lesson's `builtins.ts` probe showed that `ReadableStream.prototype` carries `[Symbol.asyncIterator]`. That is not an accident — the **WHATWG Streams API** is the web platform's standard way to model data that arrives in chunks, and it is deliberately async-iterable so `for await...of` consumes it directly. The same three types — `ReadableStream`, `WritableStream`, `TransformStream` — exist in browsers, in Node (as globals and under `node:stream/web`), and in Deno, with one shape.

A `ReadableStream<T>` is built from an **underlying source**: an object whose `start(controller)` (or `pull(controller)`) pushes chunks in with `controller.enqueue` and ends the stream with `controller.close`. Here a stream enqueues three numbers, then `for await` reads them:

```console runnable
$ cd ~/lab/async-iterators-and-streams

$ cat > webstream.ts <<'EOF'
async function main() {
  const stream = new ReadableStream<number>({
    start(controller) {
      controller.enqueue(1)
      controller.enqueue(2)
      controller.enqueue(3)
      controller.close()
    },
  })

  for await (const chunk of stream) {
    console.log("read", chunk)
  }
}

main()
EOF

$ node webstream.ts
read 1
read 2
read 3
```

The generic `ReadableStream<number>` fixes the chunk type: inside the loop, `chunk` is a `number`. The `start` method received a `ReadableStreamDefaultController<number>`, so `enqueue` only accepts numbers too — the type flows from the stream's declaration into both ends. Consuming with `for await...of` is the high-level way; it handles acquiring a reader, awaiting each chunk, and releasing the reader at the end for you.

## Reading at the low level

`for await...of` is sugar over a **reader**. Call `stream.getReader()` and you get a `ReadableStreamDefaultReader<T>` whose `read()` returns a `Promise<{ value, done }>` — the same result shape as an iterator, awaited the same way. Looping on it by hand shows what the `for await` did under the surface:

```console runnable
$ cat > reader.ts <<'EOF'
async function main() {
  const stream = new ReadableStream<string>({
    start(controller) {
      controller.enqueue("one")
      controller.enqueue("two")
      controller.close()
    },
  })

  const reader = stream.getReader()
  while (true) {
    const { value, done } = await reader.read()
    if (done) {
      break
    }
    console.log("got", value)
  }
  console.log("end")
}

main()
EOF

$ node reader.ts
got one
got two
end
```

Each `await reader.read()` resolves to `{ value, done }`: while chunks remain, `done` is `false` and `value` is the chunk; after `close()` drains, `done` is `true` and the loop breaks. This is exactly the async-iterator protocol from the first lesson, spelled out — `for await (const chunk of stream)` is the shorthand for this loop. Reach for the reader directly when you need to interleave reads with other logic, read from two streams at once, or stop without the loop's automatic `return()`.

```quiz
id: ws-read-result
question: "What does `await reader.read()` resolve to for a stream obtained from `stream.getReader()`?"
options:
  - text: "`{ value, done }` — the same result shape as an iterator's `next()`, awaited"
    correct: true
  - "The chunk value directly, with no wrapper"
  - "An array of all remaining chunks"
  - "`void` — `read()` only signals readiness"
explain: "A reader's `read()` returns a `Promise<{ value, done }>`, the async-iterator result shape. `for await...of` is sugar over exactly this loop: await `read()`, use `value`, stop on `done`."
```

## Piping: source → transform → sink

Streams compose by **piping**. `readable.pipeThrough(transform)` feeds a readable through a `TransformStream` and hands back the transform's readable side; `readable.pipeTo(writable)` drains a readable into a `WritableStream` and returns a promise that settles when it is done. Chain them and data flows source → transform → sink with backpressure handled for you:

```console runnable
$ cat > webpipe.ts <<'EOF'
async function main() {
  const source = new ReadableStream<string>({
    start(controller) {
      controller.enqueue("duck")
      controller.enqueue("goose")
      controller.close()
    },
  })

  const upper = new TransformStream<string, string>({
    transform(chunk, controller) {
      controller.enqueue(chunk.toUpperCase())
    },
  })

  const sink = new WritableStream<string>({
    write(chunk) {
      console.log("wrote", chunk)
    },
  })

  await source.pipeThrough(upper).pipeTo(sink)
  console.log("piped")
}

main()
EOF

$ node webpipe.ts
wrote DUCK
wrote GOOSE
piped
```

Read the generics as a type-checked pipeline. `TransformStream<string, string>` declares a writable side that accepts `string` and a readable side that produces `string`, so its `transform(chunk, controller)` gets a `string` chunk and enqueues a `string`. `WritableStream<string>` declares a sink that accepts `string`, so its `write(chunk)` gets a `string`. `pipeThrough` only type-checks when the source's chunk type matches the transform's input, and `pipeTo` only when the transform's output matches the sink's input — the compiler verifies the whole chain lines up. `await ... pipeTo(sink)` resolves after the last chunk has been written, which is why `piped` prints last.

```quiz
id: ws-pipe
question: "In `source.pipeThrough(upper).pipeTo(sink)`, what does `pipeThrough` return?"
options:
  - text: "The transform's readable side, so the result can be piped onward to the sink"
    correct: true
  - "A promise that resolves when everything has been written"
  - "The original source stream, unchanged"
  - "The writable side of the transform"
explain: "`pipeThrough(transform)` connects the source into the transform's writable side and returns the transform's *readable* side — a `ReadableStream` you pipe onward. `pipeTo(writable)` is the one that returns the completion promise."
```

```mistakes
- **Forgetting `controller.close()`.** A `ReadableStream` whose source never closes never ends — `for await` waits forever for a `done` that never comes. Close the stream when the source is exhausted.
- **Reusing a stream after it is locked.** `getReader()` and `pipeThrough`/`pipeTo` *lock* the stream; a second reader or pipe on the same stream throws `TypeError: locked`. A stream is consumed once. `tee()` it first if two consumers need it.
- **Confusing `pipeThrough` with `pipeTo`.** `pipeThrough(transform)` returns a readable to keep piping; `pipeTo(writable)` returns a promise that settles when done. Chain `pipeThrough`, finish with `pipeTo`.
- **Expecting the sink's `write` to run after `pipeTo` resolves.** It is the reverse: every `write` runs *first*, and `pipeTo`'s promise resolves only once the stream has fully drained into the sink.
```

## Practice

```task
id: ws-read-stream
title: Build and read a ReadableStream
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `nums.ts` that constructs a `ReadableStream<number>` whose `start(controller)` enqueues `10`, `20`, `30` and then closes. Consume it with `for await...of` and print each on its own line:

  ```
  10
  20
  30
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Pass an object with a `start(controller)` method to `new ReadableStream<number>({ ... })`.'
  - '`controller.enqueue(10)` three times, then `controller.close()`.'
  - 'Consume with `for await (const n of stream)` inside an `async function`.'
checks:
  - name: It reads the three numbers
    run: cd /home/learner/lab/async-iterators-and-streams && node nums.ts
    expect: |
      10
      20
      30
  - name: It builds a ReadableStream
    run: cd /home/learner/lab/async-iterators-and-streams && grep -qE 'new ReadableStream' nums.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-iterators-and-streams
  cat > nums.ts <<'EOF'
  async function main() {
    const stream = new ReadableStream<number>({
      start(controller) {
        controller.enqueue(10)
        controller.enqueue(20)
        controller.enqueue(30)
        controller.close()
      },
    })

    for await (const n of stream) {
      console.log(n)
    }
  }

  main()
  EOF
  node nums.ts
```

```task
id: ws-transform
title: Pipe through a transform into a sink
goal: |
  Still in `~/lab/async-iterators-and-streams`, write `pipe.ts` that builds a `ReadableStream<string>` enqueuing `"red"` and `"blue"`, a `TransformStream<string, string>` whose `transform` enqueues each chunk with `"!"` appended, and a `WritableStream<string>` whose `write` logs `saw <chunk>`. Pipe the source through the transform into the sink with `pipeThrough` and `pipeTo`, then print `end`:

  ```
  saw red!
  saw blue!
  end
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'The transform''s `transform(chunk, controller)` does `controller.enqueue(chunk + "!")`.'
  - 'The sink''s `write(chunk)` does `console.log("saw", chunk)`.'
  - '`await source.pipeThrough(transform).pipeTo(sink)` before printing `end`.'
checks:
  - name: It transforms and writes each chunk, then ends
    run: cd /home/learner/lab/async-iterators-and-streams && node pipe.ts
    expect: |
      saw red!
      saw blue!
      end
  - name: It pipes through a transform
    run: cd /home/learner/lab/async-iterators-and-streams && grep -qE 'pipeThrough' pipe.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-iterators-and-streams
  cat > pipe.ts <<'EOF'
  async function main() {
    const source = new ReadableStream<string>({
      start(controller) {
        controller.enqueue("red")
        controller.enqueue("blue")
        controller.close()
      },
    })

    const bang = new TransformStream<string, string>({
      transform(chunk, controller) {
        controller.enqueue(chunk + "!")
      },
    })

    const sink = new WritableStream<string>({
      write(chunk) {
        console.log("saw", chunk)
      },
    })

    await source.pipeThrough(bang).pipeTo(sink)
    console.log("end")
  }

  main()
  EOF
  node pipe.ts
```
