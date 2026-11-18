---
id: overloads
title: Overloads
summary: "Some functions take different shapes of input and return a different type for each. `reverse` on a string gives a string, and on an array it gives an array. A single signature with a union return type loses that link. Overloads restore it. You write several signatures that the caller sees, each pairing one input shape with its return type, followed by one implementation signature that only the body sees. This lesson writes an overloaded function, reads the type each call gets, meets the `TS2769` error when no overload matches, and shows why the implementation signature stays hidden and what the compiler does not check about it."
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
    note: "The handbook's guidance on when overloads are worth it and when a single union or generic signature is clearer. Read it before adding a third overload."
  - title: "MDN: String.prototype.length"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/length
    kind: reference
    note: "Both strings and arrays carry `.length`, which is why the first example can share one implementation body across the two overloads."
---

## Several signatures, one body

A normal function has one signature. Some functions accept more than one shape of argument, and the return type depends on which shape came in. You can describe that by writing *overload signatures*, one per accepted shape, stacked directly above the real function, whose own signature is the *implementation signature*:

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

The first two lines are overload signatures. They have no body, only a shape, and they are what a caller sees, "`len` takes a string and returns a number" or "`len` takes an array and returns a number". The third line, the one with the body, is the implementation signature. Its parameter type `string | unknown[]` has to be broad enough to accept every overload, and its body handles them all. Here a string and an array both have `.length`, so one line covers both. At the call site, `len("duck")` matches the first overload and returns `4`, and `len([1, 2, 3])` matches the second and returns `3`.

## The return type can differ per overload

The `len` example returns `number` either way, so overloads add little there. They are worth it when each input shape maps to a different return type, which a single signature cannot express. Consider a `reverse` that returns a string for a string and an array for an array:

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

Read the declaration file. Only the two overload signatures survive, and the implementation signature is gone. The inferred results are `s` as `string` and `a` as `number[]`. The compiler matched each call to its overload and returned that overload's return type. A single signature `(x: string | number[]) => string | number[]` could not do this. It would type both `s` and `a` as `string | number[]`, and every caller would have to narrow the result. Overloads keep the input shape and the output shape tied together.

```quiz
id: ov-return-link
question: "Why use overloads for `reverse` instead of one signature `(x: string | T[]) => string | T[]`?"
options:
  - text: "Because overloads tie each input shape to its own return type, so a string argument gives `string` and an array gives `T[]`, while the union signature types every result as the whole union"
    correct: true
  - "Because overloads run faster at runtime"
  - "Because a union return type is a syntax error"
  - "Because a function with more than one parameter needs overloads"
explain: "The value of overloads is the per-call link between argument type and return type. A single union signature loses it, returning the union for every call and forcing the caller to narrow. Overloads are a compile-time device and emit no extra runtime code."
```

## When no overload matches

The overload signatures are the only ones a caller may use. If a call fits none of them, the compiler reports `TS2769`, even when the implementation signature would have accepted the argument:

```console runnable
$ cat > badcall.ts <<'EOF'
function len(x: string): number
function len(x: unknown[]): number
function len(x: string | unknown[]): number {
  return x.length
}
const input: string | number[] = Math.random() > 0.5 ? "duck" : [1, 2, 3]
console.log(len(input))
EOF

$ tsc --noEmit badcall.ts
badcall.ts(7,17): error TS2769: No overload matches this call.
  The last overload gave the following error.
    Argument of type 'string | number[]' is not assignable to parameter of type 'unknown[]'.
      Type 'string' is not assignable to type 'unknown[]'.
```

`input` is `string | number[]`, which the implementation's `string | unknown[]` would accept. Each overload takes only one of the two shapes, though, and the union fits neither on its own, so the call is rejected. `TS2769` is the "no overload matches this call" error. Here it shows the error from the last overload it tried, because a `string` is not an `unknown[]`. This is the key rule. The implementation signature cannot be called from outside, and callers can use only the overloads above it. To accept the union, add a third overload, `function len(x: string | unknown[]): number`, above the implementation.

## The implementation signature is private

The compiler checks two things. Each overload must be compatible with the implementation signature, or you get `TS2394`, and the body must match the implementation signature. It does not check that the body returns the right type for each overload, so an overload can promise a return type the body never produces:

```console runnable
$ cat > lie.ts <<'EOF'
function size(x: string): string
function size(x: number): number
function size(x: string | number): string | number {
  return typeof x === "string" ? x.length : x
}
const r = size("abc")
console.log(r.toUpperCase())
EOF

$ tsc --noEmit lie.ts

$ node lie.ts
```
```text
TypeError: r.toUpperCase is not a function
```

The first overload promises a `string` for a string, but the body returns `x.length`, a number. `tsc` accepts it, because the body only has to match the implementation's `string | number`. `r` is typed `string`, so `r.toUpperCase()` passes the check and fails at runtime. Keep the implementation signature's parameters a superset of the overloads, and check that the body returns the right type on each path. Write the overloads from most specific to least specific, because the compiler picks the first one that matches.

```mistakes
- **Trying to call the implementation signature.** Its broad parameter type is for the body only. `len(input)` with a `string | number[]` is a `TS2769` error even though the implementation's `string | unknown[]` would take it, because callers see only the overloads.
- **Expecting the implementation signature to count as an overload.** The line with the body is not an overload. If you want callers to pass a union, add an explicit overload for it, because the implementation signature alone does not expose one.
- **Writing overloads that the body does not honour.** The compiler does not check the body against each overload. An overload that promises a `string` while the body returns a number for that case compiles and fails later, as `lie.ts` showed. Check each path yourself.
- **Overloading when a union or generic is clearer.** If every overload returns the same type, a single union parameter does the job. If the return type follows a generic input, use a generic. Use overloads only when the input and output shapes vary together.
```

## Practice

```task
id: ov-double
title: Overload a function on string and number
goal: |
  Work in `~/lab/functions-as-types/overloads`. Write `twice.ts` with a function `twice` that has two overload signatures above an implementation signature, one taking a `string` and returning a `string` and one taking a `number` and returning a `number`. For a string it returns the string written twice, so `"ab"` gives `"abab"`, and for a number it returns the number doubled.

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
  - 'For the string case return `x + x`, and for the number case return `x * 2`.'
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
  Still in `~/lab/functions-as-types/overloads`, write `nomatch.ts` with a function `label` overloaded on `string` and on `number`, both returning a `string`, one implementation signature and then a call `label(true)` that passes a boolean. Confirm the compiler rejects it.

  Run `tsc --noEmit nomatch.ts` and confirm the error is `TS2769`, because no overload accepts a boolean.
setup: |
  mkdir -p /home/learner/lab/functions-as-types/overloads
hints:
  - 'Two overloads: `function label(x: string): string` and `function label(x: number): string`.'
  - 'The implementation can be `function label(x: string | number): string { return String(x) }`.'
  - 'The failing call is `label(true)`, and the error code is `TS2769`.'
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
