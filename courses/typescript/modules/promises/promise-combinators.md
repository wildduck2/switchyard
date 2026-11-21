---
id: promise-combinators
title: "Promise combinators"
summary: "Four static methods combine several promises into one. `Promise.all` waits for every promise and rejects at once if any rejects, `Promise.allSettled` waits for every promise and never rejects, `Promise.race` settles with the first promise to finish either way and `Promise.any` fulfills with the first to succeed. This lesson runs all four, reads the shape of each result, which is an array of values, an array of status objects, a single value or an `AggregateError`, and shows the exact TypeScript type the compiler gives each one."
minutes: 28
objectives:
  - "Wait for every promise and collect the values with `Promise.all`"
  - "See `Promise.all` reject as soon as one input rejects"
  - "Collect every outcome, including failures, with `Promise.allSettled`"
  - "Settle on the first result with `Promise.race` and on the first success with `Promise.any`"
  - "Read the types that `Promise.all`, `allSettled`, `race` and `any` produce"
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
    note: "The fourth combinator, which settles as soon as any input settles, fulfilled or rejected. Its examples include a request timeout, built by racing the real work against a timer that rejects."
  - title: "MDN: AggregateError"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/AggregateError
    kind: reference
    note: "The error `Promise.any` rejects with when every input fails. Its `.errors` array holds each individual rejection reason, in input order."
---

## `all` returns every value or the first failure

`Promise.all` takes an iterable of promises and returns one promise. It fulfills with an array of all the values, in input order, once every input has fulfilled. But if any input rejects, the returned promise rejects at once with that reason, without waiting for the rest. That fail-fast behavior is what you want when you need all of the results or none of them:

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

The first `Promise.all` fulfills with `[ 1, 2, 3 ]`, every value in the order the promises were listed, whichever settled first. The second contains a promise that rejects, so the whole thing rejects with `boom`, and the `.then` callback never runs. Use `Promise.all` for parallel work where a single failure means the whole batch failed, such as loading all the pieces that a page needs.

```quiz
id: pcmb-all
question: "What does `Promise.all([p1, p2, p3])` do if `p2` rejects?"
options:
  - text: "The returned promise rejects at once with the reason from `p2`, without waiting for `p1` and `p3`"
    correct: true
  - "It fulfills with an array of the two successful values, because it skips failed inputs"
  - "It fulfills with `[value1, undefined, value3]`, because a failed input leaves a hole"
  - "It waits for all three and then rejects with an array of reasons, because it collects every failure"
explain: "`Promise.all` fails fast, so the first rejection rejects the combined promise with that reason. To collect every outcome, including failures, use `Promise.allSettled` instead."
```

## `allSettled` returns every outcome and never rejects

When you want to wait for everything and see each result, successes and failures alike, use `Promise.allSettled`. It never rejects. It fulfills with an array of status objects, `{ status: "fulfilled", value }` for each success and `{ status: "rejected", reason }` for each failure:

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

Both outcomes come back in input order, each tagged with its `status`. Nothing is lost and nothing throws, and you decide what to do with each item. This is the combinator for running several independent jobs and finding out how each one went, such as sending a batch of notifications where one failure should not hide the others.

```quiz
id: pcmb-settled
question: "How does `Promise.allSettled` report a promise that rejected?"
options:
  - text: "As a `{ status: \"rejected\", reason }` entry in the array it fulfills with"
    correct: true
  - "By rejecting the whole combined promise, because any failure fails the batch"
  - "By leaving it out of the result array, because only successes are listed"
  - "As a `{ status: \"fulfilled\", value: undefined }` entry, because every entry has the same status"
explain: "`allSettled` always fulfills. Each input becomes a status object, where fulfilled ones carry `value` and rejected ones carry `reason`. The combined promise itself never rejects, so there is no `.catch` to write."
```

## `race` and `any` take the first to finish

`Promise.race` settles as soon as the first input settles, with its value if it fulfilled or its reason if it rejected. Whichever finishes first wins, success or failure:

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

The 10 ms promise settles before the 30 ms one, so `race` fulfills with `"fast"`. Racing real work against a timer that rejects is the usual way to build a timeout.

`Promise.any` is like `race`, but it skips rejections and fulfills with the first promise to succeed:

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

The first input rejects, but `any` skips it and fulfills with `"first ok"`, the first success. `any` rejects only when every input rejects, and then it rejects with an `AggregateError` whose `.errors` array holds all the reasons:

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

Every input failed, so `any` rejects. The reason is an `AggregateError`, not a plain `Error`, so `err.name` prints `AggregateError`, and its `.errors` property collects each rejection in input order, `[ 'a', 'b' ]`.

## The types the compiler gives them

Each combinator has a precise type, and the compiler tracks it. Emitting a declaration file shows exactly what each one returns:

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

Read the results. From a plain array of `Promise<number>`, `all` gives `Promise<number[]>`. From a tuple of mixed promises it does better, and `allMixed` is `Promise<[number, string]>`, which keeps the type of each position. `allSettled` wraps each one in `PromiseSettledResult<T>`, the type of the status objects. `race` and `any` can produce any one of the inputs, so both are the union `Promise<string | number>`. The compiler knows the shape of every combinator's result, which is why destructuring the result of `all` or switching on the `status` of a settled entry is fully typed.

```mistakes
- **Using `Promise.all` when one failure should not sink the batch.** `all` rejects on the first failure. If you want every outcome, use `allSettled`.
- **Expecting `Promise.race` to ignore rejections.** `race` settles on the first to finish either way, so a fast rejection wins the race. `Promise.any` is the one that waits for the first success.
- **Treating the rejection from `Promise.any` as a plain `Error`.** It is an `AggregateError`, and the individual reasons are in `err.errors`, not in `err.message`.
- **Assuming the result array is in completion order.** `all` and `allSettled` return values in input order, not in the order they settled.
```

## Practice

```task
id: pcmb-all-task
title: Collect values with all
goal: |
  Work in `~/lab/promises/combine`. Write `gather.ts` with two parts:

  - A `Promise.all` call on three promises that are already resolved, for the numbers `10`, `20` and `30`.
  - A `.then` callback that adds the values and prints `sum:` followed by the total.

  The output of `node gather.ts` must be exactly:

  ```
  sum: 60
  ```
setup: |
  mkdir -p /home/learner/lab/promises/combine
hints:
  - 'Use `Promise.resolve(10)` and the others in an array passed to `Promise.all`.'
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
  Work in `~/lab/promises/combine`. Write `count.ts` with two parts:

  - A `Promise.allSettled` call on `Promise.resolve("a")`, `Promise.reject("b")` and `Promise.resolve("c")`, in that order.
  - A `.then` callback that prints how many inputs fulfilled and then how many rejected.

  The output of `node count.ts` must be exactly:

  ```
  fulfilled: 2
  rejected: 1
  ```
setup: |
  mkdir -p /home/learner/lab/promises/combine
hints:
  - 'Pass all three to `Promise.allSettled([...])`.'
  - 'In `.then`, filter the results with `r.status === "fulfilled"` and with `r.status === "rejected"`.'
  - 'Print `"fulfilled:"` and its count, and then `"rejected:"` and its count.'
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
