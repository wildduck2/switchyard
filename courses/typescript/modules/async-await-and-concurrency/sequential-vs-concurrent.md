---
id: sequential-vs-concurrent
title: "Sequential versus concurrent"
summary: "Awaiting one call and then the next runs them in sequence. The total wait is the sum of their times, which is right when each step needs the one before it and wasteful when they are independent. Starting every promise first and then awaiting them together with `Promise.all` runs them concurrently. The total wait is the longest single one, and the results come back in input order, whichever finishes first. This lesson compares the two with ordered logs, names the trap of `await` inside a loop and gives the rule for choosing between them."
minutes: 25
objectives:
  - "Run async work in sequence by awaiting one call before starting the next"
  - "Run independent work concurrently by starting all promises and then using `await Promise.all`"
  - "Explain why sequential time is the sum and concurrent time is the maximum"
  - "Recognize the trap of `await` inside a loop over independent work"
  - "Know that `Promise.all` returns results in input order, not completion order"
sources:
  - title: "MDN: Promise.all()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/all
  - title: "MDN: await"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/await
resources:
  - title: "MDN: Promise"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise
    kind: docs
    note: "The reference for the `Promise` object. A promise stands for work that has already started, which is why `Promise.all` can wait for several of them at once."
  - title: "MDN: Promise.allSettled()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/allSettled
    kind: reference
    note: "The combinator to use when you want every result even if some promises reject. The previous module covers it in full."
---

## Awaiting in sequence

Write one `await` after another and each one finishes before the next begins. The function pauses at the first `await` until that promise settles, and then moves on to the second. Give three jobs different delays and log when each one completes:

```console runnable
$ mkdir -p ~/lab/async-await-and-concurrency/concurrency

$ cd ~/lab/async-await-and-concurrency/concurrency

$ cat > seq.ts <<'EOF'
function work(label: string, ms: number): Promise<string> {
  return new Promise((resolve) => {
    setTimeout(() => {
      console.log("done", label)
      resolve(label)
    }, ms)
  })
}

async function main() {
  console.log("sequential:")
  await work("a", 30)
  await work("b", 20)
  await work("c", 10)
  console.log("all done")
}

main()
EOF

$ node seq.ts
sequential:
done a
done b
done c
all done
```

They finish in the order they were started, `a`, then `b`, then `c`, because `work("b", 20)` does not even begin until `work("a", 30)` has finished. The delays do not overlap but add up. The total time is `30 + 20 + 10 = 60` ms, the sum. That is what you want when step `b` needs the result of step `a`. It is wasteful when the three jobs have nothing to do with each other.

## Starting work concurrently

If the jobs are independent, start them all before awaiting any. Build the three promises first, which starts all three timers at once, and then pass the array to `Promise.all` and await that:

```console runnable
$ cat > con.ts <<'EOF'
function work(label: string, ms: number): Promise<string> {
  return new Promise((resolve) => {
    setTimeout(() => {
      console.log("done", label)
      resolve(label)
    }, ms)
  })
}

async function main() {
  console.log("concurrent:")
  const results = await Promise.all([work("a", 30), work("b", 20), work("c", 10)])
  console.log("results", results)
}

main()
EOF

$ node con.ts
concurrent:
done c
done b
done a
results [ 'a', 'b', 'c' ]
```

Two things changed. First, the completion order is now `c`, `b`, `a`, the order of the delays, because all three timers started together and the 10 ms one finishes first. The total time is `30` ms, the maximum, not the sum, because the jobs overlap. Second, `results` is still `[ 'a', 'b', 'c' ]`, in input order, not completion order. `Promise.all` lines its results up with the array you gave it, so you never have to sort them by which finished first.

The only difference between the two programs is where the `await` sits. In `seq.ts` each `work(...)` is awaited on its own line, so the next one waits. In `con.ts` all three `work(...)` calls run first to create the promises, and the single `await` waits for the whole array.

```quiz
id: sc-total-time
question: "Three independent jobs take 30 ms, 20 ms and 10 ms. Awaited one after another, roughly how long does the whole thing take?"
options:
  - text: "About 60 ms, the sum, because each job waits for the previous one to finish"
    correct: true
  - "About 30 ms, the maximum, because the jobs overlap"
  - "About 10 ms, the minimum, because the fastest job sets the pace"
  - "About 20 ms, the average, because the waits balance out"
explain: "Sequential awaits do not overlap, so job `b` starts only after `a` settles. The total is the sum, 60 ms. To get the 30 ms maximum you must start all three first and then use `await Promise.all`."
```

## The trap of `await` inside a loop

The easiest way to pay the sequential cost by accident is `await` inside a `for` loop over independent items:

```text
// Slow: each item waits for the previous one
const results = []
for (const id of ids) {
  results.push(await fetchItem(id))   // one at a time
}
```

If the `fetchItem` call for each id is independent, this runs them one after another and takes the sum of all their times. Start them together instead, and the total drops to the time of the slowest single fetch:

```text
// Fast: all fetches in flight at once, results in input order
const results = await Promise.all(ids.map((id) => fetchItem(id)))
```

`ids.map((id) => fetchItem(id))` builds an array of promises that are all already running, and `Promise.all` awaits them together. Use the loop only when each step depends on the previous one, such as following a cursor where the next request needs the last response. For a fixed set of independent jobs, `Promise.all` over a `map` is the default.

```quiz
id: sc-all-order
question: "`await Promise.all([a, b, c])` resolves. In what order are the results?"
options:
  - text: "In input order, so `results[0]` is the value of `a`, whichever promise settled first"
    correct: true
  - "In completion order, because each value is added when its promise settles"
  - "In reverse order, because the last promise is read first"
  - "In no fixed order, because concurrent work can finish in any order"
explain: "`Promise.all` keeps the order of the input array in its results array, whatever the completion order. That is what lets you start work concurrently and still read the results by position."
```

```mistakes
- **Awaiting independent jobs one at a time.** Awaiting `a` and then `b` on separate lines runs them in sequence for no reason when they do not depend on each other. Start both, and then use `await Promise.all([a, b])`.
- **`await` inside a `for` loop over independent items.** This runs them one at a time. Use `Promise.all(items.map(...))` unless each step needs the result of the previous one.
- **Expecting `Promise.all` results in completion order.** They come back in input order. If you need to know which finished first, log inside each job.
- **Using `Promise.all` when one rejection should not sink the rest.** `Promise.all` rejects as soon as any input rejects. When you want every outcome, use `Promise.allSettled`, which [[promises]] covers.
```

## Practice

```task
id: sc-concurrent-sum
title: Run two fetches concurrently
goal: |
  Work in `~/lab/async-await-and-concurrency/concurrency`. Write `pair.ts` with three parts:

  - A function `value(label: string, n: number): Promise<number>` whose promise resolves to `n` after a short `setTimeout`.
  - An async function `main` that starts `value("x", 2)` and `value("y", 3)` concurrently, awaits both with `Promise.all` and prints their sum.
  - A call to `main()`.

  A second check looks for `Promise.all` in `pair.ts`. The output of `node pair.ts` must be exactly:

  ```
  5
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/concurrency
hints:
  - 'Build both promises first, and then use `await Promise.all([p1, p2])`.'
  - '`Promise.all` gives you the array `[2, 3]` in input order.'
  - 'Add the two elements and print the sum.'
checks:
  - name: It prints the concurrent sum
    run: cd /home/learner/lab/async-await-and-concurrency/concurrency && node pair.ts
    expect: "5"
  - name: It uses Promise.all
    run: cd /home/learner/lab/async-await-and-concurrency/concurrency && grep -q 'Promise.all' pair.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/async-await-and-concurrency/concurrency
  cat > pair.ts <<'EOF'
  function value(label: string, n: number): Promise<number> {
    return new Promise((resolve) => setTimeout(() => resolve(n), 10))
  }

  async function main() {
    const [x, y] = await Promise.all([value("x", 2), value("y", 3)])
    console.log(x + y)
  }

  main()
  EOF
  node pair.ts
```

```task
id: sc-all-input-order
title: Prove Promise.all preserves input order
goal: |
  Work in `~/lab/async-await-and-concurrency/concurrency`. Write `order.ts` with three parts:

  - A function `work(label: string, ms: number): Promise<string>` that logs nothing and resolves to `label` after `ms` milliseconds.
  - An async function `main` that awaits `work("first", 30)`, `work("second", 5)` and `work("third", 15)` with one `Promise.all` and prints the resolved array.
  - A call to `main()`.

  Even though `second` finishes first, the array must be in input order. The output of `node order.ts` must be exactly:

  ```
  [ 'first', 'second', 'third' ]
  ```
setup: |
  mkdir -p /home/learner/lab/async-await-and-concurrency/concurrency
hints:
  - 'Pass the three promises to `Promise.all` in the order `first`, `second`, `third`.'
  - 'The result array follows the input order, not the delays.'
  - 'Print the array directly with `console.log(results)`.'
checks:
  - name: The results are in input order
    run: cd /home/learner/lab/async-await-and-concurrency/concurrency && node order.ts
    expect: "[ 'first', 'second', 'third' ]"
solution: |
  cd ~/lab/async-await-and-concurrency/concurrency
  cat > order.ts <<'EOF'
  function work(label: string, ms: number): Promise<string> {
    return new Promise((resolve) => setTimeout(() => resolve(label), ms))
  }

  async function main() {
    const results = await Promise.all([
      work("first", 30),
      work("second", 5),
      work("third", 15),
    ])
    console.log(results)
  }

  main()
  EOF
  node order.ts
```
