---
id: literal-inference-and-widening
title: Literal inference and widening
summary: "When you write `const x = \"left\"`, TypeScript infers the literal type `\"left\"`; when you write `let x = \"left\"`, it infers the wider `string`. This is widening — the compiler's rule that a mutable binding gets the general type, because you will probably reassign it, while an immutable `const` can keep the exact literal. The same widening happens to the properties of an object literal, and it is the usual reason a value you expected to be a narrow literal arrives somewhere as a plain `string` and gets rejected. This lesson shows exactly when widening happens, the error it causes, and how `as const` stops it."
minutes: 22
objectives:
  - "Explain why `const` infers a literal type but `let` infers the primitive"
  - "See that object literal properties widen to their primitive type"
  - "Read the TS2345 error when a widened value meets a literal parameter"
  - "Stop widening with `as const` where you need the narrow type"
sources:
  - title: "TypeScript Handbook: Literal Inference"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-inference
  - title: "TypeScript Handbook: const assertions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html#const-assertions
  - title: "MDN: const"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/const
resources:
  - title: "TypeScript Handbook: Everyday Types — Literal Inference"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The 'Literal Inference' section states the rule and shows the object-property case, with the two standard fixes: a type annotation, or `as const`."
  - title: "TypeScript 3.4 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html
    kind: reference
    note: "Where `as const` was introduced, with its exact effect: literal types are not widened, and object and array literals become readonly."
---

## const keeps the literal, let widens it

Write the same value two ways and the compiler infers two different types. Emit a declaration file and you can see it plainly:

```console runnable
$ mkdir -p ~/lab/unions-and-literals/literal-inference-and-widening

$ cd ~/lab/unions-and-literals/literal-inference-and-widening

$ cat > infer.ts <<'EOF'
const exact = "left"
let loose = "left"
const obj = { dir: "left" }
EOF

$ tsc --declaration --emitDeclarationOnly infer.ts

$ cat infer.d.ts
declare const exact = "left";
declare let loose: string;
declare const obj: {
    dir: string;
};
```

Three bindings, same value `"left"`, three results. `exact` is a `const`, so the compiler keeps the literal type `"left"` — the binding can never change, so the exact value is the right type. `loose` is a `let`, so it **widens** to `string` — you can reassign a `let`, so the compiler gives it the general type that any future string would satisfy. And `obj.dir`, even though `obj` is a `const`, widens to `string` too: the object itself cannot be reassigned, but its property *can* (`obj.dir = "right"` is legal), so the property gets the wide type.

That last case is the one that surprises people. The `const` protects the binding, not the contents. Any property of an object literal widens to its primitive, exactly as a `let` would.

```quiz
id: lw-const-vs-let
question: "What type does the compiler infer for `let dir = \"north\"`?"
options:
  - text: "`string`"
    correct: true
  - "`\"north\"`"
  - "`\"north\" | string`"
  - "`any`"
explain: "A `let` binding can be reassigned, so the compiler widens the inferred type to the primitive `string`. Only `const dir = \"north\"` keeps the literal type `\"north\"`, because that binding can never change."
```

## Widening causes a real error

This is not academic. The moment a widened value meets a parameter that wants a literal, you get `TS2345`:

```console runnable
$ cat > move.ts <<'EOF'
function move(dir: "left" | "right") {}
const config = { dir: "left" }
move(config.dir)
EOF

$ tsc --noEmit move.ts
move.ts(3,6): error TS2345: Argument of type 'string' is not assignable to parameter of type '"left" | "right"'.
```

Everything looks right — `config.dir` is `"left"`, and `move` accepts `"left"`. But `config.dir` was inferred as `string` (an object property, widened), and a `string` might be `"up"` or anything else, so the compiler cannot let it through to a parameter that accepts only `"left" | "right"`. The error says it exactly: argument of type `string`, parameter of type `"left" | "right"`. The value is fine; its *type* is too wide.

## as const stops the widening

The fix is to tell the compiler not to widen. The `as const` assertion (met in the module [[type-guards-and-assertions]]) infers the narrowest type instead of the widest — literals stay literal, and object properties become `readonly` literals:

```console runnable
$ cat > fixed.ts <<'EOF'
function move(dir: "left" | "right") { return dir }
const config = { dir: "left" } as const
console.log(move(config.dir))
EOF

$ node fixed.ts
left
```

With `as const` on the object literal, `config.dir` is typed `"left"` (a `readonly` literal), not `string`. Now it slots into the `"left" | "right"` parameter and the program runs, printing `left`. The two standard cures for a widening error are this `as const`, and a direct type annotation (`const config: { dir: "left" | "right" } = { dir: "left" }`) — either one pins the narrow type the parameter needs. Reach for `as const` when the value is a fixed constant; reach for an annotation when you want to name the allowed set once and reuse it.

```quiz
id: lw-fix-widening
question: "`move` wants `\"left\" | \"right\"`, but `const config = { dir: \"left\" }; move(config.dir)` fails with TS2345. What fixes it?"
options:
  - text: "Write `const config = { dir: \"left\" } as const`"
    correct: true
  - "Change `const config` to `let config`"
  - "Call `move(config.dir.toString())`"
  - "Nothing — object properties can never be passed to literal parameters"
explain: "`config.dir` was widened to `string` because it is an object property. `as const` stops the widening, keeping `dir` as the literal `\"left\"`, which the `\"left\" | \"right\"` parameter accepts. A direct annotation on `config` would work too; switching to `let` would only widen further."
```

```mistakes
- **Assuming `const` keeps literals for object properties.** It keeps the binding fixed, not the contents. `const o = { k: \"v\" }` still widens `k` to `string`.
- **Being surprised that `let x = \"a\"` is `string`, not `\"a\"`.** A `let` is reassignable, so it widens by design. Use `const`, an annotation, or `as const` to keep the literal.
- **Fixing a widening error with an assertion that lies.** `config.dir as \"left\"` is a claim, not a narrowing; prefer `as const` on the literal or a real annotation.
- **Over-reaching for `as const`.** It makes everything `readonly` and literal. Use it where you need the narrow type, not reflexively on every object.
```

## Practice

```task
id: lw-see-widening
title: See a property widen
goal: |
  Work in `~/lab/unions-and-literals/literal-inference-and-widening`. Write `shape.ts` with `const box = { kind: "square" }`, emit a declaration file, and confirm the compiler widened `kind` to `string` — not the literal `"square"`.

  Also print `box.kind` so the file runs:

  ```
  square
  ```
setup: |
  mkdir -p /home/learner/lab/unions-and-literals/literal-inference-and-widening
hints:
  - 'Do not add `as const` — you want to observe the widening.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly shape.ts` and read `shape.d.ts`.'
  - 'The declaration should show `kind: string`.'
checks:
  - name: The value runs
    run: cd /home/learner/lab/unions-and-literals/literal-inference-and-widening && node shape.ts
    expect: 'square'
  - name: The property widened to string
    run: cd /home/learner/lab/unions-and-literals/literal-inference-and-widening && tsc --declaration --emitDeclarationOnly shape.ts && grep -Eq 'kind.*string' shape.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/unions-and-literals/literal-inference-and-widening
  cat > shape.ts <<'EOF'
  const box = { kind: "square" }
  console.log(box.kind)
  EOF
  node shape.ts
  tsc --declaration --emitDeclarationOnly shape.ts
  cat shape.d.ts
```

```task
id: lw-stop-widening
title: Stop the widening with as const
goal: |
  Still in `~/lab/unions-and-literals/literal-inference-and-widening`, write `pick.ts` with a function `pick(kind: "circle" | "square")` that returns `kind`, a `const box = { kind: "square" } as const`, and a call `pick(box.kind)`. With `as const` the widened-property error is gone, so the file compiles and runs. Print the result:

  ```
  square
  ```
setup: |
  mkdir -p /home/learner/lab/unions-and-literals/literal-inference-and-widening
hints:
  - 'Add `as const` to the object literal so `kind` stays `"square"`.'
  - 'The function is `function pick(kind: "circle" | "square") { return kind }`.'
  - 'Pass `box.kind` straight into `pick`.'
checks:
  - name: as const let the literal through
    run: cd /home/learner/lab/unions-and-literals/literal-inference-and-widening && node pick.ts
    expect: 'square'
solution: |
  cd ~/lab/unions-and-literals/literal-inference-and-widening
  cat > pick.ts <<'EOF'
  function pick(kind: "circle" | "square") { return kind }
  const box = { kind: "square" } as const
  console.log(pick(box.kind))
  EOF
  node pick.ts
```
