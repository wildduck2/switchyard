---
id: backpressure
title: "Backpressure and streaming"
summary: "The reason to stream at all — rather than collect everything into an array and process it at once — is that a stream processes data in bounded memory and lets a slow consumer hold back a fast producer. That holding-back is backpressure. This lesson makes it visible with an async generator whose producer and consumer log interleaved, so you watch the producer wait for the consumer each step, then contrasts pull-based iteration with the push-based web-stream `pipeTo`, which enforces the same discipline through a queue and a high-water mark."
minutes: 26
objectives:
  - "State what backpressure is and why streaming needs it"
  - "Contrast streaming in bounded memory with buffering a whole sequence"
  - "See pull-based backpressure in an async generator, producer and consumer interleaved"
  - "Relate pull-based iteration to push-based `pipeTo` and its high-water mark"
  - "Choose streaming over collecting when data is large or unbounded"
sources:
  - title: "MDN: Streams API concepts — Backpressure"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Streams_API/Concepts#backpressure
  - title: "Node.js: Backpressuring in Streams"
    url: https://nodejs.org/en/learn/modules/backpressuring-in-streams
  - title: "WHATWG Streams Standard"
    url: https://streams.spec.whatwg.org/
resources:
  - title: "MDN: Queuing strategies"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Streams_API/Concepts#internal_queues_and_queuing_strategies
    kind: reference
    note: "How a web stream measures its buffer against a high-water mark to decide when to apply backpressure — the push-based counterpart of a generator's pull."
  - title: "Node.js: ReadableStream.pipeTo()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/ReadableStream/pipeTo
    kind: docs
    note: "The pipe method that honours backpressure for you: it only pulls from the source as fast as the destination accepts, so you rarely wire the signalling by hand."
---

## Why stream instead of collect

Every earlier lesson quietly made one choice: process values **as they arrive**, one at a time, instead of gathering them into an array first. That choice is what streaming *is*, and it buys two things. First, **bounded memory**: a stream holds a few chunks at once, so it processes a ten-gigabyte file, or an endless socket, in a fixed amount of RAM — a `const all = await collect(source)` would try to hold the whole thing and fall over. Second, **backpressure**: when the consumer is slower than the producer, the consumer can make the producer *wait* rather than let an unbounded buffer grow between them.

Backpressure is the feedback signal from a slow consumer back to a fast producer: *stop sending until I catch up.* Without it, a producer that outruns its consumer either exhausts memory buffering the backlog or drops data. With it, the whole pipeline runs at the speed of its slowest stage, in bounded space.

## Backpressure you can watch

In a pull-based async generator, backpressure is automatic and total: the producer runs **only** when the consumer pulls. Nothing is produced ahead of demand. Make the consumer slow with an `await delay` and log both sides, and the interleaving shows the producer waiting each step:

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

Read the strict alternation. The loop pulls, so `produce` runs to its first `yield` and logs `produced 1`. The consumer then `await delay(5)` and logs `consumed 1`. Only *then* does the loop pull again, resuming the generator to log `produced 2` — the producer never ran ahead while the consumer was sleeping. `produced 2` cannot appear before `consumed 1`, because the generator is suspended at its `yield` until the loop asks for the next value. That is backpressure in its purest form: a producer that physically cannot outpace its consumer, because it only advances when pulled.

```quiz
id: bp-pull
question: "In the pull-based loop above, why can `produced 2` never print before `consumed 1`?"
options:
  - text: "The generator is suspended at its `yield` until the loop pulls again, and the loop only pulls after the consumer finishes its `await`"
    correct: true
  - "`console.log` buffers output and flushes it in order at the end"
  - "`delay` makes the producer sleep, not the consumer"
  - "The generator produces all values up front and the loop replays them slowly"
explain: "A pull-based async generator advances only when its consumer calls `next()` (which `for await` does each turn). It yields `1`, suspends, and does not resume to produce `2` until the consumer's `await delay` completes and the loop pulls again. The producer cannot run ahead — that is pull-based backpressure."
```

## Pull versus push

An async generator is **pull-based**: the consumer drives, and backpressure is free because nothing moves without a pull. Web and Node streams are **push-based**: a source can enqueue chunks eagerly, so they need an explicit buffer and a limit to apply the same discipline. That limit is the **high-water mark** — the amount a stream's internal queue will hold before it signals the source to pause. When you `pipeTo` a readable into a writable, the pipe reads from the source only as fast as the writable accepts, using that queue and high-water mark to hold the source back. The built-in `pipeThrough`/`pipeTo` from the web-streams lesson, and Node's `pipeline`, all honour backpressure for you — which is exactly why you prefer them to a hand-rolled loop that reads everything and pushes as fast as it can.

The practical rule: when data is large, unbounded, or arrives over time, stream it — iterate with `for await...of`, or pipe it — so memory stays bounded and a slow stage throttles the rest. Collect into an array only when the data is small and bounded and you genuinely need every element at once.

```quiz
id: bp-pull-push
question: "Why does a web `ReadableStream` need a high-water mark while an async generator does not?"
options:
  - text: "A stream is push-based and can enqueue ahead of demand, so it needs a queue limit to signal backpressure; a generator is pull-based and only advances when pulled"
    correct: true
  - "A generator has no backpressure at all; the high-water mark adds it"
  - "The high-water mark makes the stream faster by disabling backpressure"
  - "Async generators cannot carry more than one value, so no buffer is needed"
explain: "Pull-based generators get backpressure for free: the producer runs only on a pull. Push-based streams can enqueue eagerly, so they measure their queue against a high-water mark and tell the source to pause when it fills. Both end up rate-limited by the consumer; they just reach it differently."
```

```mistakes
- **Collecting an unbounded stream into an array.** `const all = []; for await (const x of source) all.push(x)` defeats the point of streaming — it buffers the whole sequence in memory and never ends for an endless source. Process each value in the loop instead.
- **Thinking a `for await` loop can overflow memory.** It cannot, on its own — a pull-based loop holds one value at a time and the producer waits for each pull. Memory grows only if *you* accumulate into a structure inside the loop.
- **Hand-rolling a read-everything-then-push loop over a stream.** It discards backpressure: a fast source floods a slow sink. Use `pipeThrough`/`pipeTo` or `pipeline`, which throttle the source to the sink's pace.
- **Assuming push-based always means eager.** A properly wired push stream still respects its high-water mark and pauses its source. The danger is bypassing that machinery, not the push model itself.
```

## Practice

```task
id: bp-interleave
title: Make backpressure visible
goal: |
  Work in `~/lab/async-iterators-and-streams`. Write `watch.ts` with an async generator `make()` that, for `n` in `1, 2`, logs `make <n>` and yields `n`. Consume it with `for await...of`; in the loop body `await` a short delay (a `delay` helper on `setTimeout`) and then log `use <n>`. The output must alternate, proving the producer waits for the consumer:

  ```
  make 1
  use 1
  make 2
  use 2
  ```
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Log `make <n>` *before* the `yield`, inside the generator loop.'
  - 'In the consumer, `await delay(5)` before logging `use <n>`.'
  - 'Because the generator suspends at `yield`, `make 2` cannot print until the loop pulls again.'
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
  Still in `~/lab/async-iterators-and-streams`, write `sum.ts` with an async generator `numbers()` that yields `1`, `2`, `3`, `4`. Consume it with `for await...of`, keeping a running total in a single accumulator variable — do **not** push the values into an array. Print the total once the loop ends:

  ```
  10
  ```

  The point is to process each value as it arrives and hold only the running sum, not the whole sequence.
setup: |
  mkdir -p /home/learner/lab/async-iterators-and-streams
hints:
  - 'Keep a `let total = 0` outside the loop and add each value to it.'
  - 'Do not build an array; the whole idea is bounded memory.'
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
