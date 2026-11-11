---
id: annotations-and-inference
title: Annotations and inference
summary: "You can tell the compiler a type with an annotation — `const n: number` — or you can let it work the type out from the value, which it does well. The skill is knowing which to do when. Annotate where there is nothing to infer from or where you want a wider type; let inference run everywhere else, because a redundant annotation is noise the compiler would have gotten right anyway. And either way, an annotation is checked against its value, so a wrong one is caught."
minutes: 25
objectives:
  - Annotate a variable's type explicitly
  - Let the compiler infer a type and read what it inferred
  - Decide when an annotation helps and when it is just noise
  - See that a wrong annotation is caught against its value
  - Explain why a `const` narrows to a literal and a `let` widens
sources:
  - title: "TypeScript Handbook: Type Inference"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html
  - title: "TypeScript Handbook: Everyday Types — type annotations on variables"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-annotations-on-variables
  - title: "TypeScript Handbook: Variable Declarations"
    url: https://www.typescriptlang.org/docs/handbook/variable-declarations.html
resources:
  - title: "TypeScript Handbook: Contextual typing"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html#contextual-typing
    kind: docs
    note: "The other direction of inference — how a type flowing in from the surrounding context types a value you did not annotate, like a callback's parameters. The mental model for why inference reaches as far as it does."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "Where annotations go — variables, parameters, return types — and the recommendation to lean on inference for locals. The everyday reference for the choices in this lesson."
---

## Two ways the compiler learns a type

Every value in a typed program has a type, and there are two ways it gets one.

An **annotation** states it: you write `: type` and the compiler takes your word, then checks the value against it.

```console runnable
$ mkdir -p ~/lab/values-and-primitive-types/inference

$ cd ~/lab/values-and-primitive-types/inference

$ cat > annotate.ts <<'EOF'
const count: number = 42
const label: string = "ready"
EOF

$ tsc --noEmit annotate.ts

$ echo "exit $?"
exit 0
```

**Inference** works it out: you write no annotation, and the compiler reads the type off the value. This is the default, and it is good — most of the time you do not need to annotate at all:

```console runnable
$ cat > infer.ts <<'EOF'
const count = 42
const label = "ready"
EOF

$ tsc --declaration --emitDeclarationOnly infer.ts

$ cat infer.d.ts
declare const count = 42;
declare const label = "ready";
```

With no annotations, the compiler still knows `count` is `42` and `label` is `"ready"`. The two files type-check identically. The annotations in the first one were correct but *redundant* — the compiler would have gotten there alone.

## When to annotate, when to let go

The rule of thumb: **annotate where the compiler has nothing to infer from, and let inference do the rest.**

Annotate when there is no initializer to read a type from. The clearest case is a function's parameters — nothing tells the compiler what `w` and `h` are except you:

```console runnable
$ cat > area.ts <<'EOF'
function area(w: number, h: number) {
  return w * h
}
const result = area(3, 4)
EOF

$ tsc --declaration --emitDeclarationOnly area.ts

$ cat area.d.ts
declare function area(w: number, h: number): number;
declare const result: number;
```

You annotated the two parameters — you had to. But you did *not* annotate the return type, and the compiler inferred it: `area` returns `number`, because `w * h` is a number. Nor did you annotate `result`; the compiler followed `area`'s return type to give it `number`. One necessary annotation, three inferred types.

Lean on inference for local variables with initializers — annotating them adds nothing and ages badly, because if the value's type changes you have two places to update. Do reach for an annotation when you want a *wider* type than the value suggests (a variable that starts `null` but will hold a `User`), or on the public surface of a module, where an explicit return type documents the contract and stops an accidental change from silently altering it. That tradeoff is the subject of [[design-and-composition]].

```quiz
id: ann-when
question: "Which of these genuinely needs a type annotation?"
options:
  - "`const total = 3 + 4`"
  - text: "A function parameter, like the `w` in `function area(w, h)`"
    correct: true
  - "`const name = \"duck\"`"
  - "`const ready = true`"
explain: "A parameter has no initializer for the compiler to read a type from, so it must be annotated. The three `const`s all have values the compiler infers from, so annotating them is redundant."
```

## A wrong annotation is caught

An annotation is not just documentation — the compiler checks the value against it. Claim a type the value does not match, and you get an error:

```console runnable
$ cat > wrong.ts <<'EOF'
const port: number = "8080"
EOF

$ tsc --noEmit wrong.ts
wrong.ts(1,7): error TS2322: Type 'string' is not assignable to type 'number'.
```

You said `port` is a `number` and then gave it the string `"8080"`. `TS2322` is the compiler holding you to your own annotation. This is why annotations are useful even when they could be inferred: on a value that comes from outside — parsed input, an API response — an annotation pins down what you *expect*, and a mismatch is caught at the boundary instead of deep in the program.

## const narrows, let widens

One inference behaviour ties this module together. A `const` can never be reassigned, so the compiler infers the narrowest type — the literal. A `let` can change, so it infers the wider type:

```console runnable
$ cat > widen.ts <<'EOF'
const exact = "ready"
let flexible = "ready"
const count = 42
let total = 42
EOF

$ tsc --declaration --emitDeclarationOnly widen.ts

$ cat widen.d.ts
declare const exact = "ready";
declare let flexible: string;
declare const count = 42;
declare let total: number;
```

`const exact` is the literal type `"ready"`; `let flexible` is `string`. `const count` is `42`; `let total` is `number`. The compiler reasons from what *could* happen: a `const` is frozen at its value, so its type is that value; a `let` might be reassigned to any string or any number, so its type is `string` or `number`. This widening is why `const` and `let` give different inferred types from the very same literal, and it is the groundwork for literal types in [[unions-and-literals]].

```quiz
id: ann-const-let
question: "`const a = \"go\"` infers `\"go\"`, but `let b = \"go\"` infers `string`. Why the difference?"
options:
  - text: "A `const` cannot be reassigned, so its type is the exact value; a `let` might change, so it gets the wider `string`"
    correct: true
  - "`let` is older syntax"
  - "The compiler has a bug with `let`"
  - "`const` is faster"
explain: "Inference reasons about what can happen. A `const` is fixed at `\"go\"`, so the narrowest honest type is the literal `\"go\"`. A `let` could be reassigned to any string, so the compiler widens it to `string`."
```

```mistakes
- **Annotating every local variable.** `const n: number = count()` is noise — the compiler infers it. Redundant annotations add work and drift out of date. Annotate parameters and public returns; infer locals.
- **Thinking inference means \"no types.\"** Inferred code is fully typed; the types are just written by the compiler instead of by you. `const n = 42` is as strongly typed as `const n: number = 42`.
- **Assuming an annotation is only documentation.** It is checked. A wrong annotation (`const port: number = \"8080\"`) is a compile error, which is the point.
- **Being surprised a `let` lost the literal type.** `let` widens by design, because it can be reassigned. Use `const` when you want the literal type kept.
```

## Practice

```task
id: ann-infer-vs-annotate
title: Annotate only what needs it
goal: |
  Work in `~/lab/values-and-primitive-types/inference`. Write `rate.ts` with a function `perHour(total: number, hours: number)` that returns `total / hours`, and a `const result` assigned `perHour(100, 4)`. Annotate ONLY the two parameters — leave the return type and `result` to inference. Print `result`:

  ```
  25
  ```

  Then emit a declaration file and confirm the compiler inferred the function's return type as `number` on its own.
setup: |
  mkdir -p /home/learner/lab/values-and-primitive-types/inference
hints:
  - 'Annotate the parameters: `function perHour(total: number, hours: number)`. No return annotation.'
  - 'Print with `console.log(result)`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly rate.ts` and read `rate.d.ts`.'
checks:
  - name: The program prints the computed rate
    run: cd /home/learner/lab/values-and-primitive-types/inference && node rate.ts
    expect: '25'
  - name: The declaration shows an inferred number return type
    run: cd /home/learner/lab/values-and-primitive-types/inference && tsc --declaration --emitDeclarationOnly rate.ts && grep -Eq 'perHour.*number.*number.*number' rate.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/values-and-primitive-types/inference
  cat > rate.ts <<'EOF'
  function perHour(total: number, hours: number) {
    return total / hours
  }
  const result = perHour(100, 4)
  console.log(result)
  EOF
  node rate.ts
  tsc --declaration --emitDeclarationOnly rate.ts
  cat rate.d.ts
```

```task
id: ann-catch-wrong
title: Make an annotation catch a mismatch
goal: |
  Still in `~/lab/values-and-primitive-types/inference`, write `expect.ts` with a single `const limit` annotated as a `number` but mistakenly assigned the string `"50"`. Run `tsc --noEmit expect.ts`, capture the output into `report.txt`, and confirm it reported `TS2322` — the annotation catching the wrong value.
setup: |
  mkdir -p /home/learner/lab/values-and-primitive-types/inference
hints:
  - 'Write `const limit: number = "50"` — the annotation and the value disagree.'
  - 'Capture both streams: `tsc --noEmit expect.ts > report.txt 2>&1`.'
  - 'Add `|| true` since tsc exits non-zero on the error.'
checks:
  - name: The annotation caught the type mismatch
    run: cd /home/learner/lab/values-and-primitive-types/inference && grep -q 'TS2322' report.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/values-and-primitive-types/inference
  cat > expect.ts <<'EOF'
  const limit: number = "50"
  EOF
  tsc --noEmit expect.ts > report.txt 2>&1 || true
  cat report.txt
```
