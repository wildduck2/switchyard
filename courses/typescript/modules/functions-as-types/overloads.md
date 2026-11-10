---
id: overloads
title: Overloads
summary: "Some functions genuinely take different shapes of input and, crucially, return a different type for each — `reverse` on a string gives a string, on an array gives an array. A single signature with a union return type loses that link. **Overloads** restore it: you write several signatures the caller sees, each pairing one input shape with its matching return, followed by one implementation signature only the body sees. This lesson writes an overloaded function, reads the type each call gets, meets the `TS2769` error when no overload matches, and learns why the implementation signature stays hidden."
minutes: 25
objectives:
  - "Write several overload signatures above one implementation signature"
  - "See a call pick the matching overload and get its specific return type"
  - "Read the `TS2769` error when no overload matches a call"
  - "Explain why the implementation signature is invisible to callers"
  - "Prefer a union parameter or a generic when overloads add nothing"
sources:
  - title: "TypeScript Handbook: Function Overloads"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#function-overloads
  - title: "TypeScript Handbook: Overload Signatures and the Implementation Signature"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#overload-signatures-and-the-implementation-signature
  - title: "MDN: Array.prototype.reverse()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/reverse
resources:
  - title: "TypeScript Handbook: Writing Good Overloads"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#writing-good-overloads
    kind: docs
    note: "The official guidance on when overloads earn their keep and when a single union or generic signature is clearer. Read it before adding a third overload."
  - title: "MDN: String.prototype.length"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/length
    kind: reference
    note: "Both strings and arrays carry `.length`, which is why the first example can share one implementation body across the two overloads."
---

## Several signatures, one body

A normal function has one signature. But some functions accept more than one shape of argument, and the *return* type depends on which shape came in. You can describe that by writing **overload signatures** — one per accepted shape — stacked directly above the real function, whose own signature is the **implementation signature**:

```console runnable
$ mkdir -p ~/lab/functions-as-types/overloads

$ cd ~/lab/functions-as-types/overloads

$ cat > len.ts <<'EOF'
function len(x: string): number
function len(x: unknown[]): number
function len(x: string | unknown[]): number {
  return x.length
}
console.log(len("duck"))
console.log(len([1, 2, 3]))
EOF

$ node len.ts
4
3
```

The first two lines are overload signatures — they have no body, just a shape. They are what a caller sees: "`len` takes a string and returns a number" or "`len` takes an array and returns a number." The third line, *with* the body, is the implementation signature. Its parameter type `string | unknown[]` has to be broad enough to accept every overload, and its body handles them all — here both a string and an array have `.length`, so one line covers both. At the call site, `len("duck")` matches the first overload and `len([1, 2, 3])` the second; each returns `4` and `3`.

## The return type can differ per overload

The `len` example returns `number` either way, so overloads buy little there. They earn their keep when each input shape maps to a *different* return type — the thing a single signature cannot express. Consider a `reverse` that returns a string for a string and an array for an array:

```console runnable
$ cat > reverse.ts <<'EOF'
function reverse(x: string): string
function reverse<T>(x: T[]): T[]
function reverse(x: string | unknown[]): string | unknown[] {
  return typeof x === "string"
    ? [...x].reverse().join("")
    : [...x].reverse()
}
const s = reverse("duck")
const a = reverse([1, 2, 3])
console.log(s)
console.log(a)
EOF

$ tsc --declaration --emitDeclarationOnly reverse.ts

$ cat reverse.d.ts
declare function reverse(x: string): string;
declare function reverse<T>(x: T[]): T[];
declare const s: string;
declare const a: number[];
```

Read the declaration file: only the two overload signatures survive — the implementation signature is gone. And look at the inferred results: `s` is `string`, `a` is `number[]`. The compiler matched each call to its overload and handed back that overload's exact return type. A single signature `(x: string | number[]) => string | number[]` could not do this: it would type *both* `s` and `a` as `string | number[]`, forcing a needless narrowing on every result. Overloads keep the input shape and the output shape tied together.

```quiz
id: ov-return-link
question: "Why use overloads for `reverse` instead of one signature `(x: string | T[]) => string | T[]`?"
options:
  - text: "Overloads tie each input shape to its own return type, so a string argument is typed `string` and an array argument `T[]`; the union signature would type every result as the whole union"
    correct: true
  - "Overloads run faster at runtime"
  - "A union return type is a syntax error"
  - "Overloads are required whenever a function has more than one parameter"
explain: "The value of overloads is the per-call link between argument type and return type. A single union signature loses it, returning the union for every call and forcing the caller to narrow. Overloads are a compile-time device — they emit no extra runtime code."
```

## When no overload matches

The overload signatures are the only ones a caller may use. If a call fits none of them, the compiler reports `TS2769` — even when the implementation signature would have accepted the argument:

```console runnable
$ cat > badcall.ts <<'EOF'
function len(x: string): number
function len(x: unknown[]): number
function len(x: string | unknown[]): number {
  return x.length
}
console.log(len(42))
EOF

$ tsc --noEmit badcall.ts
badcall.ts(6,17): error TS2769: No overload matches this call.
  The last overload gave the following error.
    Argument of type 'number' is not assignable to parameter of type 'unknown[]'.
```

`len(42)` is rejected: `42` is neither a `string` nor an `unknown[]`, so no overload matches. `TS2769` is the "no overload matches this call" error, and it reports why each candidate failed, ending with the last one tried. This is the key rule to internalize: **the implementation signature is not callable from outside.** Even though its parameter is `string | unknown[]`, callers can only use the overloads above it — and `number` is in neither.

## The implementation signature is private

Because the implementation signature is invisible, it is your responsibility to keep the overloads honest. The compiler checks that the body is assignable to the implementation signature, but it does **not** cross-check that each overload is truly covered by the body — so an overload can promise a return the body never actually produces, and no error appears until runtime. Keep the implementation signature's parameters a true superset of the overloads, and make sure the body returns the right type for each case. Write the overloads from most specific to least, so the compiler tries the tightest match first.

```mistakes
- **Trying to call the implementation signature.** Its broad parameter type is for the body only. `len(42)` is a TS2769 error even though `string | unknown[]`-the-implementation would take it conceptually — callers see only the overloads.
- **Putting the implementation signature's shape among the overloads.** The line with the body is not an overload. If you want callers to accept a union, add an explicit overload for it; the implementation signature alone does not expose one.
- **Writing overloads whose bodies disagree with them.** The compiler does not verify each overload against the body. An overload claiming `=> string` whose body returns a number for that case compiles and crashes later. Check each path yourself.
- **Overloading when a union or generic is clearer.** If every overload returns the same type, a single union parameter does the job. If the return simply mirrors a generic input, use a generic. Reach for overloads only when input and output shapes vary together.
```

## Practice

```task
id: ov-double
title: Overload a function on string and number
goal: |
  Work in `~/lab/functions-as-types/overloads`. Write `twice.ts` with a function `twice` that has two overload signatures — one taking a `string` and returning a `string`, one taking a `number` and returning a `number` — above an implementation signature. For a string it returns the string repeated twice (`"ab"` → `"abab"`); for a number it returns the number doubled.

  Call it with `"ab"` and with `21`, and print each result:

  ```
  abab
  42
  ```
setup: |
  mkdir -p /home/learner/lab/functions-as-types/overloads
hints:
  - 'Two overload signatures with no body: `function twice(x: string): string` and `function twice(x: number): number`.'
  - 'The implementation signature takes `string | number` and branches on `typeof x`.'
  - 'For the string case return `x + x`; for the number case return `x * 2`.'
checks:
  - name: Each overload returns its own type at runtime
    run: cd /home/learner/lab/functions-as-types/overloads && node twice.ts
    expect: |
      abab
      42
  - name: The declaration keeps two overload signatures and hides the implementation
    run: cd /home/learner/lab/functions-as-types/overloads && tsc --declaration --emitDeclarationOnly twice.ts && grep -c 'declare function twice' twice.d.ts
    expect: '2'
solution: |
  cd ~/lab/functions-as-types/overloads
  cat > twice.ts <<'EOF'
  function twice(x: string): string
  function twice(x: number): number
  function twice(x: string | number): string | number {
    return typeof x === "string" ? x + x : x * 2
  }
  console.log(twice("ab"))
  console.log(twice(21))
  EOF
  node twice.ts
  tsc --declaration --emitDeclarationOnly twice.ts
```

```task
id: ov-no-match
title: Watch a call match no overload
goal: |
  Still in `~/lab/functions-as-types/overloads`, write `nomatch.ts` with a function `label` overloaded on `string` (returns `string`) and `number` (returns `string`), one implementation signature, and then a call `label(true)` passing a boolean. Confirm the compiler rejects it.

  Run `tsc --noEmit nomatch.ts` and confirm the error is `TS2769` — no overload accepts a boolean.
setup: |
  mkdir -p /home/learner/lab/functions-as-types/overloads
hints:
  - 'Two overloads: `function label(x: string): string` and `function label(x: number): string`.'
  - 'The implementation can be `function label(x: string | number): string { return String(x) }`.'
  - 'The failing call is `label(true)`; the error code is TS2769.'
checks:
  - name: The boolean call matches no overload
    run: cd /home/learner/lab/functions-as-types/overloads && tsc --noEmit nomatch.ts 2>&1 | grep -q 'TS2769' && echo caught
    expect: caught
solution: |
  cd ~/lab/functions-as-types/overloads
  cat > nomatch.ts <<'EOF'
  function label(x: string): string
  function label(x: number): string
  function label(x: string | number): string {
    return String(x)
  }
  console.log(label(true))
  EOF
  tsc --noEmit nomatch.ts
```
