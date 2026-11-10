---
id: generics-vs-any
title: Generics versus any
summary: "When a function should work over many types, it is tempting to type it with `any` and move on. But `any` is not 'any type' — it is 'stop checking', and it throws away the link between what goes in and what comes out, so a wrong call compiles and crashes at runtime. A generic keeps that link: the return type is tied to the argument type, so the compiler still catches misuse. This lesson puts the two side by side on the same function, watches `any` let a bug through to a runtime crash, and watches the generic catch the same bug at compile time."
minutes: 23
objectives:
  - "Explain that `any` disables checking rather than standing for every type"
  - "See an `any`-typed function compile a misuse that crashes at runtime"
  - "See a generic version catch the same misuse at compile time"
  - "Describe the input-to-output link a generic keeps and `any` discards"
  - "Choose a generic over `any` for code that works across types"
sources:
  - title: "TypeScript Handbook: any"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
  - title: "MDN: String.prototype.toUpperCase()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/String/toUpperCase
resources:
  - title: "TypeScript Handbook: unknown"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#unknown
    kind: docs
    note: "The safe counterpart to `any`: `unknown` accepts any value but forces a check before use. When you truly do not know a type, reach for `unknown`, not `any`."
  - title: "TypeScript Handbook: Do's and Don'ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html#any
    kind: reference
    note: "The official advice against `any` in public types, and what to use instead. A generic is usually the answer when a type must vary."
---

## any means "stop checking"

The name is misleading. `any` does not mean "a value of any type" — it means "turn the type checker off for this value." Anything is allowed on an `any`: any property, any call, any assignment. That is exactly why a mistake slips through. Here is a `first`-style function typed with `any`:

```console runnable
$ mkdir -p ~/lab/generics

$ cd ~/lab/generics

$ cat > anybug.ts <<'EOF'
function firstAny(xs: any[]): any {
  return xs[0]
}

const n = firstAny([1, 2, 3])
console.log(n.toUpperCase())
EOF

$ tsc --noEmit anybug.ts

$ echo "exit $?"
exit 0
```

The compiler is silent and exits `0`. It accepted `n.toUpperCase()` even though `n` is the number `1` — because `n` is `any`, and `any` permits anything. The type checker did not look. Now run it:

```console runnable
$ node anybug.ts
```
```text
TypeError: n.toUpperCase is not a function
```

The bug the compiler waved through is a real crash: `1` has no `toUpperCase`, so the program throws. `any` gave you nothing — it moved a mistake the compiler could have caught into a runtime failure your users hit. This is the cost of `any`: it is a hole in the type system, and everything that flows through it is unchecked.

```quiz
id: gva-any-meaning
question: "What does typing a value `any` actually do?"
options:
  - text: "Disables type checking for that value — any property or call is allowed"
    correct: true
  - "Restricts it to primitive types only"
  - "Makes it a union of every built-in type"
  - "Checks it more strictly than usual"
explain: "`any` is an escape hatch that switches off checking for a value, not a type that stands for every possibility. Any operation is permitted, so mistakes compile and surface at runtime. Its safe counterpart is `unknown`, which forces a check first."
```

## A generic keeps the link

Now the same function with a type parameter instead of `any`. The element type flows from the argument into the return, so the compiler knows what came back — and checks what you do with it:

```console runnable
$ cat > genericcatch.ts <<'EOF'
function first<T>(xs: T[]): T | undefined {
  return xs[0]
}

const n = first([1, 2, 3])
console.log(n.toUpperCase())
EOF

$ tsc --noEmit genericcatch.ts
genericcatch.ts(6,13): error TS18048: 'n' is possibly 'undefined'.
genericcatch.ts(6,15): error TS2339: Property 'toUpperCase' does not exist on type 'number'.
```

Two errors, both the bug caught before it can run. `first([1, 2, 3])` infers `T` as `number`, so `n` is `number | undefined` — and the compiler reports both problems: `n` might be `undefined` (`TS18048`), and even when present it is a `number`, which has no `toUpperCase` (`TS2339`). The generic kept the link between input and output that `any` discarded. Same code shape, opposite outcome: one ships a crash, the other refuses to compile.

```quiz
id: gva-generic-link
question: "With `function first<T>(xs: T[]): T | undefined`, why does the compiler reject `first([1, 2, 3]).toUpperCase()`?"
options:
  - text: "`T` is inferred as `number`, so the result is `number | undefined`, which has no `toUpperCase`"
    correct: true
  - "Generics forbid calling methods on the result"
  - "`first` returns `any`, so nothing can be called"
  - "Arrays of numbers are not allowed"
explain: "The generic ties the return type to the argument. `[1, 2, 3]` makes `T` be `number`, so the result is `number | undefined`. The compiler checks `toUpperCase` against that and rejects it — the exact mistake `any` let through."
```

## Why the link matters

Picture the function as a pipe. With `any`, both ends of the pipe are open: a value goes in and an untyped value comes out, and the compiler has no idea the two are related, so it cannot check either end. With a generic, the pipe is labelled `T` at both ends: whatever type enters is the type that leaves, and the compiler enforces that relationship everywhere the result is used.

That relationship is the whole value of a generic. `any` is occasionally unavoidable at the ragged edge of a program — a value from a source you truly cannot type — but even there, `unknown` is almost always the better choice, because it demands a check before use instead of silently allowing everything. Inside your own code, a function that works across types wants a type parameter, not `any`. Reach for `any` and you have not made the code general; you have made it unchecked.

```mistakes
- **Typing a flexible function `any` instead of generic.** `any` works across types by not checking any of them. A type parameter works across types *and* keeps them checked. Prefer the generic.
- **Thinking `any` and `unknown` are the same.** `any` allows every operation; `unknown` allows none until you narrow. When a type is genuinely unknown, use `unknown`.
- **Letting `any` spread.** An `any` result infects everything it touches — assign it somewhere and that becomes effectively unchecked too. A generic result stays precisely typed.
- **Using `any` to silence an error you do not understand.** It hides the mistake rather than fixing it. Find why the types disagree; usually a type parameter or a narrow is the real fix.
```

## Practice

```task
id: gva-generic-catches
title: The generic catches the misuse
goal: |
  Work in `~/lab/generics`. Write `head.ts` with a generic `head<T>(xs: T[]): T | undefined` returning `xs[0]`. Then call it on `[1, 2, 3]`, assign to a `const`, and try to call `.toUpperCase()` on the result. Confirm the compiler rejects it — the generic knows the element is a number.

  Run `tsc --noEmit head.ts` and confirm an error mentioning `toUpperCase` with code `TS2339`.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'The signature is `head<T>(xs: T[]): T | undefined`.'
  - '`head([1, 2, 3])` makes the result `number | undefined`.'
  - 'Calling `toUpperCase` on a number is TS2339.'
checks:
  - name: The generic rejects a string method on a number result
    run: cd /home/learner/lab/generics && tsc --noEmit head.ts 2>&1 | grep -q 'TS2339' && echo caught
    expect: caught
solution: |
  cd ~/lab/generics
  cat > head.ts <<'EOF'
  function head<T>(xs: T[]): T | undefined {
    return xs[0]
  }

  const h = head([1, 2, 3])
  console.log(h.toUpperCase())
  EOF
  tsc --noEmit head.ts
```

```task
id: gva-any-hides
title: The any version hides it
goal: |
  Still in `~/lab/generics`, write `headany.ts` with the same shape but typed with `any`: `headAny(xs: any[]): any` returning `xs[0]`, then the identical misuse — call `.toUpperCase()` on the result of `headAny([1, 2, 3])`. Confirm the compiler accepts it, proving `any` turned off the check that the generic kept.

  Run `tsc --noEmit headany.ts` and confirm it is silent and exits `0`.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Type both the parameter and the return `any`.'
  - 'A clean `tsc --noEmit` prints nothing; capture `echo clean`.'
  - 'The point is that the same misuse now compiles.'
checks:
  - name: The any version compiles the misuse cleanly
    run: cd /home/learner/lab/generics && tsc --noEmit headany.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/generics
  cat > headany.ts <<'EOF'
  function headAny(xs: any[]): any {
    return xs[0]
  }

  const h = headAny([1, 2, 3])
  console.log(h.toUpperCase())
  EOF
  tsc --noEmit headany.ts && echo clean
```
