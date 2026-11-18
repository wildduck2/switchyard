---
id: promise-combinators
title: "Promise combinators"
summary: "Four static methods combine several promises into one: `Promise.all` waits for every promise and fails fast if any rejects, `Promise.allSettled` waits for every promise and never rejects, `Promise.race` settles with the first promise to finish either way, and `Promise.any` settles with the first to succeed. This lesson runs all four, reads the exact shape each result takes (an array of values, an array of status objects, a single value, an `AggregateError`) and reveals the precise TypeScript types the compiler gives each one."
minutes: 28
objectives:
  - "Wait for every promise and collect the values with `Promise.all`"
  - "See `Promise.all` reject as soon as one input rejects"
  - "Collect every outcome regardless of failure with `Promise.allSettled`"
  - "Settle on the first result with `Promise.race`, and the first success with `Promise.any`"
  - "Read the types `Promise.all`, `allSettled`, `race` and `any` produce"
sources:
  - title: "MDN: Promise.all()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/all
  - title: "MDN: Promise.allSettled()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/allSettled
  - title: "MDN: Promise.any()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/any
resources:
  - title: "MDN: Promise.race()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Promise/race
    kind: docs
    note: "The fourth combinator: it settles as soon as any input settles, fulfilled or rejected. The reference for the timeout pattern, where you race real work against a rejecting timer."
  - title: "MDN: AggregateError"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AggregateError
    kind: reference
    note: "The error `Promise.any` rejects with when every input fails. Its `.errors` array holds each individual rejection reason, in input order."
---

## all: everything, or the first failure

`Promise.all` takes an iterable of promises and returns one promise. It fulfils with an **array of all the values**, in input order, once every input has fulfilled. But if **any** input rejects, the returned promise rejects immediately with that reason. It does not wait for the rest. That is the "fail fast" behaviour you want when you need all of the results or none of them:

```console runnable
$ mkdir -p ~/lab/promises/combine

$ cd ~/lab/promises/combine

$ cat > all.ts <<'EOF'
const a = Promise.resolve(1)
const b = Promise.resolve(2)
const c = Promise.resolve(3)

Promise.all([a, b, c]).then((values) => {
  console.log("all:", values)
})

const good = Promise.resolve("ok")
const fails = Promise.reject(new Error("boom"))

Promise.all([good, fails])
  .then((values) => console.log("never:", values))
  .catch((err) => console.log("all rejected:", err.message))
EOF

$ node all.ts
all: [ 1, 2, 3 ]
all rejected: boom
```

The first `Promise.all` fulfils with `[ 1, 2, 3 ]`: every value, in the order the promises were listed, regardless of which settled first. The second contains a rejecting promise, so the whole thing rejects with `boom`; the `.then` never runs. Use `Promise.all` for fan-out work where a single failure means the batch is a failure, such as loading all the pieces a page needs, for instance.

```quiz
id: pcmb-all
question: "What does `Promise.all([p1, p2, p3])` do if `p2` rejects?"
options:
  - text: "The returned promise rejects immediately with `p2`'s reason, without waiting for `p1` and `p3`"
    correct: true
  - "It fulfils with an array containing the two successful values and skips `p2`"
  - "It fulfils with `[value1, undefined, value3]`"
  - "It waits for all three and then rejects with an array of reasons"
explain: "`Promise.all` is fail-fast: the first rejection rejects the combined promise with that reason. To collect every outcome including failures, use `Promise.allSettled` instead."
```

## allSettled: every outcome, never a rejection

When you want to wait for everything and see each result (successes *and* failures), reach for `Promise.allSettled`. It never rejects. It fulfils with an array of **status objects**: `{ status: "fulfilled", value }` for each success and `{ status: "rejected", reason }` for each failure:

```console runnable
$ cat > settled.ts <<'EOF'
const good = Promise.resolve("ok")
const fails = Promise.reject("boom")

Promise.allSettled([good, fails]).then((results) => {
  console.log(results)
})
EOF

$ node settled.ts
[
  { status: 'fulfilled', value: 'ok' },
  { status: 'rejected', reason: 'boom' }
]
```

Both outcomes come back, in input order, each tagged with its `status`. Nothing is lost and nothing throws: you decide per item what to do. This is the combinator for "do all of these independent things and tell me how each one went," like sending a batch of notifications where one failure should not hide the others.

```quiz
id: pcmb-settled
question: "How does `Promise.allSettled` report a promise that rejected?"
options:
  - text: "As a `{ status: \"rejected\", reason }` entry in its fulfilled result array"
    correct: true
  - "By rejecting the whole combined promise"
  - "By omitting it from the result array"
  - "As a `{ status: \"fulfilled\", value: undefined }` entry"
explain: "`allSettled` always fulfils. Each input becomes a status object: fulfilled ones carry `value`, rejected ones carry `reason`. The combined promise itself never rejects, so there is no `.catch` to write."
```

## race and any: the first to finish

`Promise.race` settles as soon as the **first** input settles, with its value if it fulfilled, or its reason if it rejected. Whichever crosses the line first wins, success or failure:

```console runnable
$ cat > race.ts <<'EOF'
function after<T>(ms: number, value: T): Promise<T> {
  return new Promise((resolve) => setTimeout(() => resolve(value), ms))
}

Promise.race([after(30, "slow"), after(10, "fast")]).then((winner) => {
  console.log("race winner:", winner)
})
EOF

$ node race.ts
race winner: fast
```

The 10ms promise settles before the 30ms one, so `race` fulfils with `"fast"`. Racing real work against a rejecting timer is the standard way to build a timeout.

`Promise.any` is race's optimistic cousin: it ignores rejections and fulfils with the first promise to **succeed**:

```console runnable
$ cat > any.ts <<'EOF'
function after<T>(ms: number, value: T): Promise<T> {
  return new Promise((resolve) => setTimeout(() => resolve(value), ms))
}

Promise.any([Promise.reject(new Error("x")), after(10, "first ok")]).then((v) => {
  console.log("any value:", v)
})
EOF

$ node any.ts
any value: first ok
```

The first input rejects, but `any` steps over it and fulfils with `"first ok"`, the first *success*. `any` only rejects when **every** input rejects, and then it rejects with an `AggregateError` whose `.errors` array holds all the reasons:

```console runnable
$ cat > anyfail.ts <<'EOF'
Promise.any([
  Promise.reject(new Error("a")),
  Promise.reject(new Error("b")),
]).catch((err) => {
  console.log("name:", err.name)
  console.log("errors:", err.errors.map((e: Error) => e.message))
})
EOF

$ node anyfail.ts
name: AggregateError
errors: [ 'a', 'b' ]
```

Every input failed, so `any` rejects. The reason is an `AggregateError` (not a plain `Error`), and its `.errors` property collects each rejection in input order: `[ 'a', 'b' ]`.

## The types the compiler gives them

Each combinator has a precise type, and the compiler tracks it. A declaration reveal shows exactly what each returns:

```console runnable
$ cat > combtypes.ts <<'EOF'
const nums = [Promise.resolve(1), Promise.resolve(2)]
const mixed: [Promise<number>, Promise<string>] = [
  Promise.resolve(1),
  Promise.resolve("a"),
]

const allNums = Promise.all(nums)
const allMixed = Promise.all(mixed)
const settled = Promise.allSettled(mixed)
const raced = Promise.race(mixed)
const anyOf = Promise.any(mixed)
EOF

$ tsc --declaration --emitDeclarationOnly combtypes.ts

$ cat combtypes.d.ts
declare const nums: Promise<number>[];
declare const mixed: [Promise<number>, Promise<string>];
declare const allNums: Promise<number[]>;
declare const allMixed: Promise<[number, string]>;
declare const settled: Promise<[PromiseSettledResult<number>, PromiseSettledResult<string>]>;
declare const raced: Promise<string | number>;
declare const anyOf: Promise<string | number>;
```

Read the results. From a plain array of `Promise<number>`, `all` gives `Promise<number[]>`. From a **tuple** of mixed promises it does better: `allMixed` is `Promise<[number, string]>`, preserving each position's type. `allSettled` wraps each in `PromiseSettledResult<T>`, the status-object type. `race` and `any` can produce any one of the inputs, so both are the **union** `Promise<string | number>`. The compiler knows the shape of every combinator's output, which is why destructuring `all`'s result or switching on a settled entry's `status` is fully typed.

```mistakes
- **Reaching for `Promise.all` when one failure should not sink the batch.** `all` rejects on the first failure. If you want every outcome, use `allSettled`.
- **Expecting `Promise.race` to ignore rejections.** `race` settles on the first to finish *either way*, so a fast rejection wins the race. `Promise.any` is the one that waits for the first success.
- **Treating `Promise.any`'s rejection as a normal `Error`.** It is an `AggregateError`; the individual reasons live on `err.errors`, not `err.message`.
- **Assuming the result array is in completion order.** `all` and `allSettled` return values in *input* order, not the order they settled.
```

## Practice

```task
id: pcmb-all-task
title: Collect values with all
goal: |
  Work in `~/lab/promises/combine`. Write `gather.ts` that builds three already-resolved promises for the numbers `10`, `20` and `30`, combines them with `Promise.all`, and in `.then` logs the sum.

  The output must be exactly:

  ```
  sum: 60
  ```
setup: |
  mkdir -p /home/learner/lab/promises/combine
hints:
  - 'Use `Promise.resolve(10)` and so on, in an array passed to `Promise.all`.'
  - 'The `.then` callback receives an array `[10, 20, 30]`.'
  - 'Sum it with `values.reduce((a, b) => a + b, 0)`.'
checks:
  - name: all collects the values and the sum is 60
    run: cd /home/learner/lab/promises/combine && node gather.ts
    expect: 'sum: 60'
solution: |
  cd ~/lab/promises/combine
  cat > gather.ts <<'EOF'
  Promise.all([Promise.resolve(10), Promise.resolve(20), Promise.resolve(30)])
    .then((values) => {
      const sum = values.reduce((a, b) => a + b, 0)
      console.log("sum:", sum)
    })
  EOF
  node gather.ts
```

```task
id: pcmb-settled-task
title: Count outcomes with allSettled
goal: |
  Still in `~/lab/promises/combine`, write `count.ts` that passes a fulfilled promise (`Promise.resolve("a")`), a rejected one (`Promise.reject("b")`), and another fulfilled one (`Promise.resolve("c")`) to `Promise.allSettled`, then logs how many fulfilled and how many rejected.

  The output must be exactly:

  ```
  fulfilled: 2
  rejected: 1
  ```
setup: |
  mkdir -p /home/learner/lab/promises/combine
hints:
  - 'Pass all three to `Promise.allSettled([...])`.'
  - 'In `.then`, filter the results by `r.status === "fulfilled"` and `=== "rejected"`.'
  - 'Log `"fulfilled:"` then the count, and `"rejected:"` then the count.'
checks:
  - name: allSettled reports two fulfilled and one rejected
    run: cd /home/learner/lab/promises/combine && node count.ts
    expect: |
      fulfilled: 2
      rejected: 1
solution: |
  cd ~/lab/promises/combine
  cat > count.ts <<'EOF'
  Promise.allSettled([
    Promise.resolve("a"),
    Promise.reject("b"),
    Promise.resolve("c"),
  ]).then((results) => {
    const ok = results.filter((r) => r.status === "fulfilled").length
    const bad = results.filter((r) => r.status === "rejected").length
    console.log("fulfilled:", ok)
    console.log("rejected:", bad)
  })
  EOF
  node count.ts
```
