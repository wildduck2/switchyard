---
id: backpressure
title: "Backpressure and streaming"
summary: "A stream processes data in bounded memory and lets a slow consumer hold back a fast producer, which is why you stream instead of collecting everything into an array first. Holding the producer back is called backpressure. This lesson makes it visible with an async generator whose producer and consumer both log, so you can watch the producer wait for the consumer at each step. It then pipes a web stream with `pipeTo` and watches the source read ahead of the sink, but only as far as its queue and high-water mark allow."
minutes: 26
objectives:
  - "State what backpressure is and why streaming needs it"
  - "Contrast streaming in bounded memory with buffering a whole sequence"
  - "See backpressure in an async generator, where the producer runs only when the consumer pulls"
  - "See backpressure in `pipeTo`, where the source reads ahead only up to its high-water mark"
  - "Choose streaming over collecting when data is large or unbounded"
sources:
  - title: "MDN: Streams API Concepts (Backpressure)"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Streams_API/Concepts#backpressure
  - title: "Node.js Learn: Backpressuring in Streams"
    url: https://nodejs.org/learn/modules/backpressuring-in-streams
  - title: "WHATWG Streams Standard"
    url: https://streams.spec.whatwg.org/
resources:
  - title: "MDN: Streams API Concepts (Internal Queues and Queuing Strategies)"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Streams_API/Concepts#internal_queues_and_queuing_strategies
    kind: reference
    note: "How a web stream measures its queue against a high-water mark to decide when to apply backpressure."
  - title: "MDN: ReadableStream pipeTo() Method"
    url: https://developer.mozilla.org/en-US/docs/Web/API/ReadableStream/pipeTo
    kind: docs
    note: "The pipe method that applies backpressure for you. It reads from the source only as fast as the destination accepts chunks, so you rarely need to signal the source by hand."
---

## Why stream instead of collect

Every earlier lesson in this module processed values as they arrived, one at a time, instead of gathering them into an array first. That is what streaming means, and it gives you two things.

- Memory stays bounded. A stream holds a few chunks at a time, so it can process a ten-gigabyte file or a socket that never closes in a fixed amount of memory. Code such as `const all = await collect(source)` tries to hold the whole sequence at once and runs out of memory.
- The consumer can apply backpressure. When the consumer is slower than the producer, the consumer can make the producer wait, instead of letting a buffer between them grow without limit.

*Backpressure* is the signal from a slow consumer back to a fast producer to stop sending until the consumer catches up. Without it, a producer that outruns its consumer either fills memory with the backlog or drops data. With it, the whole pipeline runs at the speed of its slowest stage, in bounded memory.

## Backpressure you can watch

An async generator is *pull-based*, which means that the producer runs only when the consumer pulls, so backpressure comes with it. Nothing is produced before the consumer asks for it. Make the consumer slow with an `await delay`, log both sides, and the order of the lines shows the producer waiting at each step:

```console runnable
$ cd ~/lab/async-iterators-and-streams

$ cat > pull.ts <<'EOF'
function delay(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

async function* produce(): AsyncGenerator<number> {
  for (let n = 1; n <= 3; n = n + 1) {
    console.log("produced", n)
    yield n
  }
}

async function main() {
  for await (const n of produce()) {
    await delay(5)
    console.log("consumed", n)
  }
  console.log("done")
}

main()
EOF

$ node pull.ts
produced 1
consumed 1
produced 2
consumed 2
produced 3
consumed 3
done
```

The lines alternate strictly. The loop pulls, so `produce` runs to its first `yield` and logs `produced 1`. The consumer then waits on `delay(5)` and logs `consumed 1`. Only then does the loop pull again, which resumes the generator to log `produced 2`. The producer did not run ahead while the consumer was waiting. `produced 2` cannot appear before `consumed 1`, because the generator is paused at its `yield` until the loop asks for the next value. A producer that moves only when it is pulled can never get ahead of its consumer.

```quiz
id: bp-pull
question: "In the pull-based loop above, why can `produced 2` never print before `consumed 1`?"
options:
  - text: "Because the generator is paused at its `yield` until the loop pulls again, and the loop pulls only after the consumer finishes its `await`"
    correct: true
  - "Because `console.log` buffers its output and prints it in order at the end"
  - "Because `delay` makes the producer wait, not the consumer"
  - "Because the generator produces all values first and the loop replays them slowly"
explain: "An async generator advances only when its consumer calls `next()`, which `for await` does on each turn. It yields `1`, pauses and does not resume to produce `2` until the `await delay` of the consumer completes and the loop pulls again. The producer cannot run ahead, and that is backpressure in a pull-based sequence."
```

## Pull versus push

Web streams and Node streams are *push-based*. A source can enqueue chunks before anyone asks for them, so a stream keeps an internal queue with a limit. That limit is the *high-water mark*, the amount the queue holds before the stream tells the source to pause. This source counts up to 5 and logs each time the stream pulls from it, with a high-water mark of 2. The sink takes 10 ms to write each chunk:

```console runnable
$ cat > push.ts <<'EOF'
function delay(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

async function main() {
  let n = 0
  const source = new ReadableStream<number>(
    {
      pull(controller) {
        n = n + 1
        console.log("pulled", n)
        controller.enqueue(n)
        if (n === 5) {
          controller.close()
        }
      },
    },
    { highWaterMark: 2 },
  )

  const sink = new WritableStream<number>({
    async write(chunk) {
      await delay(10)
      console.log("wrote", chunk)
    },
  })

  await source.pipeTo(sink)
  console.log("done")
}

main()
EOF

$ node push.ts
pulled 1
pulled 2
pulled 3
wrote 1
pulled 4
wrote 2
pulled 5
wrote 3
wrote 4
wrote 5
done
```

The stream calls `pull` whenever its queue holds fewer chunks than the high-water mark. The second argument to the constructor, `{ highWaterMark: 2 }`, sets that mark to two chunks. Before the sink has written anything, the source has been pulled three times. Pulls 1 and 2 fill the queue up to the mark as soon as the stream is built. Pull 3 refills the queue after the pipe takes chunk 1 and passes it to the sink. The pipe passes the sink a new chunk only after the sink has finished the previous write, so from then on each `wrote` line lets one more `pull` happen. After pull 5 the source closes the stream, and the last three lines are the sink writing the chunks that were already in the queue.

So a stream does run ahead of its consumer, unlike the generator, but only as far as its high-water mark allows. `pipeTo` and `pipeThrough` from the web-streams lesson and the `pipeline` of Node all apply backpressure for you in this way. A loop that you write yourself to read everything from a source and push it into a sink as fast as it can does not, so use the built-in pipes.

When data is large, has no end or arrives over time, stream it with `for await...of` or a pipe, so that memory stays bounded and a slow stage holds back the rest. Collect into an array only when the data is small and bounded and you need every element at once.

```quiz
id: bp-pull-push
question: "Why does a web `ReadableStream` need a high-water mark while an async generator does not?"
options:
  - text: "Because a stream can enqueue chunks before they are asked for, so it needs a limit on its queue, while a generator advances only when it is pulled"
    correct: true
  - "Because a generator has no backpressure at all, and the high-water mark adds it"
  - "Because the high-water mark makes the stream faster by turning backpressure off"
  - "Because an async generator can yield only one value, so it needs no queue"
explain: "A generator gets backpressure from pulling, because the producer runs only when the consumer pulls. A stream can enqueue chunks ahead of time, so it measures its queue against a high-water mark and tells the source to pause when the queue is full. In both cases the consumer sets the pace, and they reach it in different ways."
```

```mistakes
- **Collecting an unbounded stream into an array.** `const all = []; for await (const x of source) all.push(x)` holds the whole sequence in memory, and for a source that never ends, the loop never ends either. Process each value inside the loop instead.
- **Thinking that a `for await` loop can fill memory on its own.** It cannot. The loop holds one value at a time, and the producer waits for each pull. Memory grows only if your code adds each value to a structure inside the loop.
- **Writing your own loop that reads everything from a stream and pushes it into a sink.** That loop has no backpressure, so a fast source floods a slow sink. Use `pipeThrough`, `pipeTo` or `pipeline`, which hold the source to the pace of the sink.
- **Assuming that a push-based stream reads without limit.** A stream still respects its high-water mark and pauses its source when the queue is full. The danger is code that goes around the stream, not the push model.
```

## Practice

```task
id: bp-interleave
title: Make backpressure visible
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `watch.ts` with four parts, in this order:

  - A `delay(ms)` helper that returns a promise resolved by `setTimeout`.
  - An async generator `async function* make()` that, for `n` from `1` to `2`, logs `make` and `n` and then yields `n`.
  - An `async function` that loops over `make()` with `for await...of`, awaits a short `delay` in the loop body and then logs `use` and `n`.
  - A call to that function.

  The output alternates, which shows that the producer waits for the consumer. A second check looks for `async function* make` and `for await` in `watch.ts`. The output of `node watch.ts` must be exactly:

  ```
  make 1
  use 1
  make 2
  use 2
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Log `make` before the `yield`, inside the loop of the generator.'
  - 'In the consumer, write `await delay(5)` before logging `use`.'
  - 'The generator pauses at `yield`, so `make 2` cannot print until the loop pulls again.'
checks:
  - name: Producer and consumer alternate
    run: cd /home/learner/lab/async-iterators-and-streams && node watch.ts
    expect: |
      make 1
      use 1
      make 2
      use 2
  - name: It uses an async generator and for await
    run: cd /home/learner/lab/async-iterators-and-streams && grep -qE 'async function\* make' watch.ts && grep -qE 'for await' watch.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-iterators-and-streams
  cat > watch.ts <<'EOF'
  function delay(ms: number): Promise<void> {
    return new Promise((resolve) => setTimeout(resolve, ms))
  }

  async function* make(): AsyncGenerator<number> {
    for (let n = 1; n <= 2; n = n + 1) {
      console.log("make", n)
      yield n
    }
  }

  async function main() {
    for await (const n of make()) {
      await delay(5)
      console.log("use", n)
    }
  }

  main()
  EOF
  node watch.ts
```

```task
id: bp-stream-not-collect
title: Sum a stream without collecting it
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `sum.ts` with three parts, in this order:

  - An async generator `numbers()` that yields `1`, `2`, `3` and `4`.
  - An `async function` that loops over `numbers()` with `for await...of`, adds each value to a running total in one variable and prints the total after the loop.
  - A call to that function.

  Do not push the values into an array. The program processes each value as it arrives and holds only the running total, not the whole sequence. A second check fails if `sum.ts` contains `.push(`. The output of `node sum.ts` must be exactly:

  ```
  10
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Keep a `let total = 0` outside the loop and add each value to it.'
  - 'Do not build an array, because the goal is bounded memory.'
  - 'Print `total` after the loop.'
checks:
  - name: It streams the sum to 10
    run: cd /home/learner/lab/async-iterators-and-streams && node sum.ts
    expect: |
      10
  - name: It does not collect into an array
    run: cd /home/learner/lab/async-iterators-and-streams && ! grep -qE '\.push\(' sum.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-iterators-and-streams
  cat > sum.ts <<'EOF'
  async function* numbers(): AsyncGenerator<number> {
    yield 1
    yield 2
    yield 3
    yield 4
  }

  async function main() {
    let total = 0
    for await (const n of numbers()) {
      total = total + n
    }
    console.log(total)
  }

  main()
  EOF
  node sum.ts
```
