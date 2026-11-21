---
id: web-streams
title: "Web streams"
summary: "The WHATWG Streams API, with `ReadableStream`, `WritableStream` and `TransformStream`, is the streaming API built into the platform, and the same API runs in browsers, Node and Deno. This lesson reads a `ReadableStream<number>` in two ways, first with `for await...of` and then with a loop over `getReader()` and `read()`. It then connects a source through a `TransformStream` to a `WritableStream` with `pipeThrough` and `pipeTo`, and it watches the generics check the chunk type at each stage of the pipe."
minutes: 28
objectives:
  - "Construct a `ReadableStream<T>` with an underlying source and `controller.enqueue`"
  - "Consume a readable stream with `for await...of`"
  - "Read a stream at the low level with `getReader()` and `read()`"
  - "Pipe a source through a `TransformStream` into a `WritableStream`"
  - "Read how the stream generics type each stage of a pipe"
sources:
  - title: "MDN: Streams API Concepts"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Streams_API/Concepts
  - title: "MDN: ReadableStream"
    url: https://developer.mozilla.org/en-US/docs/Web/API/ReadableStream
  - title: "MDN: Using Readable Streams"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Streams_API/Using_readable_streams
resources:
  - title: "MDN: TransformStream"
    url: https://developer.mozilla.org/en-US/docs/Web/API/TransformStream
    kind: reference
    note: "A stream with two sides that `pipeThrough` sends data across. Data goes into its writable side and comes out of its readable side, and its `transform` method maps each chunk."
  - title: "MDN: WritableStream"
    url: https://developer.mozilla.org/en-US/docs/Web/API/WritableStream
    kind: reference
    note: "The end of a pipe that receives the data. Its `write` method is called once per chunk, and `pipeTo` returns a promise that settles after the last chunk has been written into it."
  - title: "WHATWG Streams Standard"
    url: https://streams.spec.whatwg.org/
    kind: docs
    note: "The specification behind every stream type in this lesson, which browsers and Node both implement. It also defines how web streams apply backpressure, which the backpressure lesson covers."
---

## A stream is an async iterable

The `builtins.ts` program in the first lesson of this module showed that a `ReadableStream` has `[Symbol.asyncIterator]`. That is by design. The *WHATWG Streams API* is the standard web API for data that arrives in chunks, and its readable streams are async-iterable so that `for await...of` can consume them directly. The same three types, `ReadableStream`, `WritableStream` and `TransformStream`, exist in browsers, in Deno and in Node, where they are globals and are also exported from `node:stream/web`.

A `ReadableStream<T>` is built from an *underlying source*, an object with a `start(controller)` or a `pull(controller)` method. That method adds chunks with `controller.enqueue` and ends the stream with `controller.close`. Here a stream enqueues three numbers, and then `for await` reads them:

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

The type argument in `ReadableStream<number>` sets the chunk type, so inside the loop `chunk` is a `number`. The `start` method receives a `ReadableStreamDefaultController<number>`, so `enqueue` accepts only numbers too. The one type argument types both ends of the stream. `for await...of` is the high-level way to read a stream. It gets a reader, awaits each chunk and releases the reader at the end for you.

## Reading at the low level

`for await...of` is a shorter way to use a *reader*. `stream.getReader()` returns a `ReadableStreamDefaultReader<T>`, whose `read()` returns a `Promise<{ value, done }>`. That is the same result shape as an iterator, and you await it in the same way. A loop over `read()` by hand shows what `for await` does for you:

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

Each `await reader.read()` resolves to `{ value, done }`. While chunks remain, `done` is `false` and `value` is the chunk. Once the stream is closed and every chunk has been read, `done` is `true` and the loop breaks. This is the async iterator protocol from the first lesson, written out, and `for await (const chunk of stream)` is the short form of this loop.

Use the reader directly when you need to mix reads with other logic or read from two streams at once. A reader also lets you stop reading and keep the stream. A `break` out of `for await` cancels the stream, which calls the `cancel` method of its underlying source. A reader can instead call `releaseLock()`, and a later reader or loop gets the chunks that remain.

```quiz
id: ws-read-result
question: "What does `await reader.read()` resolve to for a stream obtained from `stream.getReader()`?"
options:
  - text: "`{ value, done }`, because `read()` uses the same result shape as the `next()` of an iterator"
    correct: true
  - "The chunk itself, because a reader removes the wrapper"
  - "An array of all remaining chunks, because `read()` reads the whole stream"
  - "`void`, because `read()` only signals that a chunk is ready"
explain: "The `read()` method of a reader returns a `Promise<{ value, done }>`, the result shape of an async iterator. `for await...of` runs this same loop for you. It awaits `read()`, uses `value` and stops on `done`."
```

## Piping a source through a transform to a sink

Streams connect by *piping*. `readable.pipeThrough(transform)` sends a readable stream through a `TransformStream` and returns the readable side of the transform. `readable.pipeTo(writable)` writes every chunk of a readable stream into a `WritableStream` and returns a promise that settles when it is done. Chain them and data flows from the source through the transform to the sink, with backpressure handled for you:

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

`TransformStream<string, string>` declares a writable side that accepts `string` and a readable side that produces `string`, so its `transform(chunk, controller)` gets a `string` chunk and enqueues a `string`. `WritableStream<string>` declares a sink that accepts `string`, so its `write(chunk)` gets a `string`. `await ... pipeTo(sink)` resolves after the last chunk has been written, which is why `piped` prints last.

The generics also let the compiler check that the stages fit together. Pipe a stream of numbers into a transform that expects strings:

```console runnable
$ cat > badpipe.ts <<'EOF'
const numbers = new ReadableStream<number>({
  start(controller) {
    controller.enqueue(1)
    controller.close()
  },
})

const upper = new TransformStream<string, string>({
  transform(chunk, controller) {
    controller.enqueue(chunk.toUpperCase())
  },
})

numbers.pipeThrough(upper)
EOF

$ tsc --noEmit badpipe.ts
badpipe.ts(14,21): error TS2345: Argument of type 'TransformStream<string, string>' is not assignable to parameter of type 'ReadableWritablePair<string, number>'.
  Types of property 'writable' are incompatible.
    Type 'WritableStream<string>' is not assignable to type 'WritableStream<number>'.
      Type 'string' is not assignable to type 'number'.
```

The position `(14,21)` points at `upper`, the argument to `pipeThrough`. `ReadableWritablePair<string, number>` is the type that `pipeThrough` expects here. Its first type argument is the chunk type that comes out of the pair, which the compiler took from `upper`. Its second is the chunk type that goes in, which must be `number` because the source produces numbers. The indented lines narrow the problem down. The `writable` side of `upper` is a `WritableStream<string>`, and the pipe needs a `WritableStream<number>`. `pipeTo` checks the sink in the same way, so the compiler catches a stage that does not fit before any data flows.

```quiz
id: ws-pipe
question: "In `source.pipeThrough(upper).pipeTo(sink)`, what does `pipeThrough` return?"
options:
  - text: "The readable side of the transform, because the result is piped on to the sink"
    correct: true
  - "A promise that resolves when everything has been written, because the pipe runs to the end first"
  - "The original source stream, because `pipeThrough` only attaches the transform to it"
  - "The writable side of the transform, because data goes into the transform next"
explain: "`pipeThrough(transform)` connects the source to the writable side of the transform and returns its readable side, a `ReadableStream` that you pipe onward. `pipeTo(writable)` is the method that returns a promise that settles at the end."
```

```mistakes
- **Forgetting `controller.close()`.** A `ReadableStream` whose source never closes never ends, so a `for await` loop over it waits for a `done` that never comes. In Node, once nothing else is pending, the process exits while the loop still waits, and the code after the loop never runs. Close the stream when the source has no more data.
- **Reusing a stream after it is locked.** `getReader()`, `pipeThrough` and `pipeTo` lock the stream. A second `getReader()` on the same stream throws `TypeError [ERR_INVALID_STATE]: Invalid state: ReadableStream is locked`, and a second `pipeTo` returns a promise that rejects with a similar error. A stream is read once, so call `tee()` first if two consumers need it.
- **Expecting a stream to stay open after `break`.** A `break` out of `for await` cancels the stream. Read with a reader and call `releaseLock()` if you want to stop reading and keep the rest of the stream.
- **Confusing `pipeThrough` with `pipeTo`.** `pipeThrough(transform)` returns a readable stream to keep piping, and `pipeTo(writable)` returns a promise that settles when the pipe is done. Chain `pipeThrough` calls and finish with `pipeTo`.
- **Expecting the `write` of the sink to run after `pipeTo` resolves.** It is the other way around. Every `write` runs first, and the promise from `pipeTo` resolves only after the last chunk has been written to the sink.
```

## Practice

```task
id: ws-read-stream
title: Build and read a ReadableStream
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `nums.ts` with an `async function` that does two things, in this order, and a call to that function:

  - Build a `ReadableStream<number>` whose `start(controller)` enqueues `10`, `20` and `30` and then closes the stream.
  - Loop over the stream with `for await...of` and print each number.

  A second check looks for `new ReadableStream` in `nums.ts`. The output of `node nums.ts` must be exactly:

  ```
  10
  20
  30
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Pass an object with a `start(controller)` method to `new ReadableStream<number>({ ... })`.'
  - 'Call `controller.enqueue` once for each number, and then call `controller.close()`.'
  - 'Read the stream with `for await (const n of stream)` inside the `async function`.'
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
  Work in `~/lab/async-iterators-and-streams`. Write `pipe.ts` with an `async function` that does four things, in this order, and a call to that function:

  - Build a `ReadableStream<string>` that enqueues `"red"` and `"blue"` and then closes.
  - Build a `TransformStream<string, string>` whose `transform` enqueues each chunk with `"!"` added to the end.
  - Build a `WritableStream<string>` whose `write` prints `saw` and the chunk.
  - Pipe the source through the transform into the sink with `pipeThrough` and `pipeTo`, await the pipe and then print `end`.

  A second check looks for `pipeThrough` in `pipe.ts`. The output of `node pipe.ts` must be exactly:

  ```
  saw red!
  saw blue!
  end
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'The `transform(chunk, controller)` method of the transform calls `controller.enqueue(chunk + "!")`.'
  - 'The `write(chunk)` method of the sink calls `console.log("saw", chunk)`.'
  - 'Write `await source.pipeThrough(transform).pipeTo(sink)` before printing `end`.'
checks:
  - name: It transforms and writes each chunk and then ends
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
