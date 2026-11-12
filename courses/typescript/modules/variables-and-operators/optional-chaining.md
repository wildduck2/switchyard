---
id: optional-chaining
title: Optional chaining
summary: "Optional chaining, written `?.`, reaches into a value that might be absent without crashing: if the thing on the left is `null` or `undefined`, the whole access short-circuits and evaluates to `undefined` instead of throwing. It works on property access, on method calls with `?.()`, and on index access with `?.[]`. In the type system it adds `undefined` to the result, which is exactly the signal to finish the job with `??` or a check. This lesson shows all three forms, what they return, and how they pair with the nullish operator from the previous lesson."
minutes: 20
objectives:
  - "Reach into possibly-absent values with `?.` without a crash"
  - "Use the three forms: property `?.`, call `?.()`, and index `?.[]`"
  - "Explain that `?.` short-circuits the whole chain to `undefined`"
  - "Read how `?.` makes the result type `T | undefined`"
  - "Finish an optional chain with `??` to supply a default"
sources:
  - title: "MDN: Optional chaining (?.)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Optional_chaining
  - title: "TypeScript 3.7: Optional chaining"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-7.html#optional-chaining
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
resources:
  - title: "MDN: Nullish coalescing (??)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Nullish_coalescing
    kind: reference
    note: "The partner operator: `?.` produces `undefined` on a missing value, and `??` turns that `undefined` into a default. The two are written together constantly."
  - title: "MDN: Optional chaining with function calls"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Optional_chaining#optional_chaining_with_function_calls
    kind: docs
    note: "The `?.()` form for calling a method that may not exist — the exact case of an optional callback or a feature-detected API. Worth reading for the one gotcha: it checks for null/undefined, not for \"is it callable.\""
---

## Reaching into what might be missing

When a value might be absent, reading a property of it is a classic crash: `user.addr.city` throws if `addr` is undefined. The old guard was `user.addr && user.addr.city`. Optional chaining replaces that with `?.`, which checks the left side and short-circuits to `undefined` if it is `null` or `undefined`:

```console runnable
$ mkdir -p ~/lab/variables-and-operators/chaining

$ cd ~/lab/variables-and-operators/chaining

$ cat > city.ts <<'EOF'
type User = { name: string; addr?: { city: string } }
const a: User = { name: "Ada", addr: { city: "Lovelace" } }
const b: User = { name: "Bo" }
console.log(a.addr?.city)
console.log(b.addr?.city)
EOF

$ node city.ts
Lovelace
undefined
```

`a.addr?.city` reads `"Lovelace"` because `a.addr` is present. `b.addr?.city` is `undefined` — `b` has no `addr`, so `?.` stops there and returns `undefined` instead of throwing "cannot read properties of undefined." The `?` sits on the side that might be missing: `a.addr?.city` means "if `addr` exists, read its `city`."

## Three forms: property, call and index

`?.` comes in three shapes. You have seen property access. **Optional call** `?.()` calls a function only if it exists — the right tool for an optional callback:

```console runnable
$ cat > call.ts <<'EOF'
type Logger = { log?: (m: string) => void }
const silent: Logger = {}
const loud: Logger = { log: (m) => console.log("LOG " + m) }
loud.log?.("hi")
silent.log?.("nope")
console.log("done")
EOF

$ node call.ts
LOG hi
done
```

`loud.log?.("hi")` calls the function and prints `LOG hi`. `silent.log?.("nope")` does nothing at all — `log` is undefined, so `?.()` short-circuits and never calls it, which is why `"nope"` never appears. **Optional index** `?.[]` does the same for bracket access:

```console runnable
$ cat > index.ts <<'EOF'
const rows: string[] | undefined = undefined
console.log(rows?.[0])
EOF

$ node index.ts
undefined
```

`rows?.[0]` would throw if you wrote `rows[0]` on an undefined `rows`; with `?.[` it quietly yields `undefined`. All three forms follow the same rule: check the left, and if it is nullish, stop and produce `undefined`.

```quiz
id: oc-short-circuit
question: "`b` has no `addr` property. What does `b.addr?.city` evaluate to?"
options:
  - text: "`undefined` — `?.` short-circuits the whole access when the left side is nullish"
    correct: true
  - "It throws a TypeError"
  - "`null`"
  - "An empty string"
explain: "Optional chaining checks the value on its left; because `b.addr` is `undefined`, the chain stops and the whole expression is `undefined`, with no crash. That is the difference from a plain `b.addr.city`, which would throw."
```

## The type becomes T | undefined

Because `?.` can produce `undefined`, the type of the whole expression gains `undefined`. The compiler makes this explicit — emit a declaration file and read the inferred return type:

```console runnable
$ cat > typed.ts <<'EOF'
function cityOf(u: { addr?: { city: string } }) {
  return u.addr?.city
}
EOF

$ tsc --declaration --emitDeclarationOnly typed.ts

$ cat typed.d.ts
declare function cityOf(u: {
    addr?: {
        city: string;
    };
}): string | undefined;
```

`city` is a `string`, but `cityOf` returns `string | undefined`, because the `?.` might short-circuit. That `| undefined` is not noise — it is the compiler telling you the value may be missing, so you must handle that case before using it as a `string`. Trying to use the result directly as a `string` would be a type error, the kind [[narrowing]] teaches you to resolve.

## Finishing the chain with ??

The natural partner is `??` from the previous lesson. An optional chain produces `undefined` when something is missing; `??` turns that `undefined` into a real default, and the result is a plain value again — no `| undefined` left to handle:

```console runnable
$ cat > fallback.ts <<'EOF'
type User = { addr?: { city: string } }
function cityOr(u: User) {
  return u.addr?.city ?? "unknown"
}
console.log(cityOr({}))
console.log(cityOr({ addr: { city: "Paris" } }))
EOF

$ node fallback.ts
unknown
Paris
```

`cityOr({})` is `"unknown"`: `?.` yields `undefined`, then `??` supplies the default. `cityOr({ addr: { city: "Paris" } })` is `"Paris"`: the chain succeeds, so `??` keeps it. `value?.deep?.path ?? fallback` is one of the most common lines you will write — reach safely, then default.

```mistakes
- **Using `?.` everywhere "to be safe".** Only put it where a value genuinely can be nullish. On a value the type says is always present, `?.` adds a spurious `| undefined` to the result and hides real mistakes.
- **Forgetting the result is now `T | undefined`.** The compiler adds `undefined` to the type. Supply a default with `?? ` or narrow it; do not assume the chain succeeded.
- **Thinking `?.()` checks \"is it a function\".** It only checks for `null`/`undefined`. If the property exists but is not callable, `?.()` still throws. It guards absence, not type.
- **Reaching for `&&` guards out of habit.** `a && a.b && a.b.c` works but is noisy. `a?.b?.c` says the same thing and reads better.
```

## Practice

```task
id: oc-deep-read
title: Read a nested value safely
goal: |
  Work in `~/lab/variables-and-operators/chaining`. Write `profile.ts` with a type `Profile = { contact?: { email?: string } }` and a function `emailOf(p: Profile)` that returns the email if present and the string `"no email"` otherwise, using optional chaining and `??`.

  Call it with `{}`, then `{ contact: {} }`, then `{ contact: { email: "ada@x.io" } }`, and print each:

  ```
  no email
  no email
  ada@x.io
  ```
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/chaining
hints:
  - 'Reach with `p.contact?.email`, which is `string | undefined`.'
  - 'Default it with `?? "no email"`.'
  - 'Both the empty object and the one with an empty `contact` yield the default.'
checks:
  - name: Each level of absence falls back correctly
    run: cd /home/learner/lab/variables-and-operators/chaining && node profile.ts
    expect: |
      no email
      no email
      ada@x.io
  - name: It uses optional chaining and the nullish default
    run: cd /home/learner/lab/variables-and-operators/chaining && grep -q '?.' profile.ts && grep -q '??' profile.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/variables-and-operators/chaining
  cat > profile.ts <<'EOF'
  type Profile = { contact?: { email?: string } }
  function emailOf(p: Profile): string {
    return p.contact?.email ?? "no email"
  }
  console.log(emailOf({}))
  console.log(emailOf({ contact: {} }))
  console.log(emailOf({ contact: { email: "ada@x.io" } }))
  EOF
  node profile.ts
```

```task
id: oc-optional-call
title: Call a callback only if it was given
goal: |
  Still in `~/lab/variables-and-operators/chaining`, write `notify.ts` with a function `run(onDone?: () => void)` that does its work (prints `working`) and then calls `onDone` with `?.()` — so it is called only when one was passed.

  Call `run()` with no argument, then `run(() => console.log("finished"))`. The output must be:

  ```
  working
  working
  finished
  ```
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/chaining
hints:
  - 'The parameter is optional: `onDone?: () => void`.'
  - 'Invoke it with `onDone?.()` so a missing callback is skipped.'
  - 'The first `run()` prints only `working`; the second also runs the callback.'
checks:
  - name: The callback runs only when supplied
    run: cd /home/learner/lab/variables-and-operators/chaining && node notify.ts
    expect: |
      working
      working
      finished
  - name: It calls the callback with optional-call syntax
    run: cd /home/learner/lab/variables-and-operators/chaining && grep -q '?.(' notify.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/variables-and-operators/chaining
  cat > notify.ts <<'EOF'
  function run(onDone?: () => void) {
    console.log("working")
    onDone?.()
  }
  run()
  run(() => console.log("finished"))
  EOF
  node notify.ts
```
