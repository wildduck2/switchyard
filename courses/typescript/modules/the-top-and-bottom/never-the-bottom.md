---
id: never-the-bottom
title: "never, the bottom"
summary: "`never` is the empty type — the type with no values at all, the bottom of the hierarchy — and reading it as \"this can never happen\" explains everywhere it turns up: the return type of a function that throws or loops forever, the thing a union collapses to when you remove its last member, and the residue of a value narrowed until no case is left. This lesson shows `never` being inferred, watches it vanish from a union, pins down its backwards assignability (it flows into every type but nothing flows into it), and uses that last rule as the seed of the exhaustiveness check in the next lesson."
minutes: 25
objectives:
  - "Read `never` as the empty type: no value ever has it"
  - "See `never` inferred as the return type of a function that never returns"
  - "Watch `never` disappear when it is a member of a union"
  - "Explain that `never` is assignable to every type, but only `never` is assignable to `never`"
  - "Recognize `never` as the residue of a fully narrowed value"
sources:
  - title: "TypeScript Handbook: never"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-never-type
  - title: "TypeScript Handbook: Functions returning never"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#never
  - title: "MDN: throw"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/throw
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The narrowing chapter in full — `never` is the residue it leaves when a union is taken apart until no member remains."
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
    kind: docs
    note: "Where the `never` return type is set among the other function types, with the distinction from `void` that this lesson draws out."
---

## The type with no values

Every type is a set of values. `string` is the set of all strings; `boolean` is the set `{ true, false }`; the literal type `"cat"` is the one-element set `{ "cat" }`. Follow that down and you reach the empty set — a type that no value belongs to at all. That is `never`, the **bottom type**. Where `unknown` sits at the top as "every value," `never` sits at the bottom as "no value."

A type that nothing inhabits sounds useless, but it is how the compiler says *this can never happen*, and that shows up in more places than you would guess. The trick to reading `never` everywhere is to keep translating it back to that one phrase.

## A function that never returns

If a function always throws, or loops forever, it never hands a value back to its caller. What should its return type be? Not `undefined` — it does not return `undefined`, it does not return *at all*. The honest answer is `never`. Emit a declaration file and watch the compiler infer it:

```console runnable
$ mkdir -p ~/lab/the-top-and-bottom/never

$ cd ~/lab/the-top-and-bottom/never

$ cat > infer.ts <<'EOF'
export const fail = (message: string) => {
  throw new Error(message)
}
export const forever = () => {
  while (true) {}
}
EOF

$ tsc --declaration --emitDeclarationOnly infer.ts

$ cat infer.d.ts
export declare const fail: (message: string) => never;
export declare const forever: () => never;
```

Both are `never`. `fail` always throws, `forever` never finishes its loop, so neither reaches the point of returning — the return type is the empty type, because the set of values they return is empty. This makes `never` genuinely useful at runtime: a helper typed to return `never` is a promise that control does not come back, which the compiler then uses to narrow code after a call to it.

One wrinkle worth knowing: the inference above works because `fail` and `forever` are **arrow functions**. A `function` *declaration* that throws is inferred as `void`, not `never`, for backward compatibility — so when you write a throwing helper as `function fail() {...}` and want the `never`, you annotate it explicitly:

```console runnable
$ cat > annotated.ts <<'EOF'
export function fail(message: string): never {
  throw new Error(message)
}
EOF

$ tsc --declaration --emitDeclarationOnly annotated.ts

$ cat annotated.d.ts
export declare function fail(message: string): never;
```

The explicit `: never` both documents the intent and lets every caller benefit from the no-return narrowing. Reach for it on any `assertNever`, `panic`, or `exit`-style helper.

```quiz
id: never-return
question: "What is the return type of `const boom = () => { throw new Error() }`?"
options:
  - text: "`never` — the function never returns a value, so its return set is empty"
    correct: true
  - "`void` — it returns nothing"
  - "`undefined`"
  - "`Error`"
explain: "An arrow function that always throws never reaches a return, so its return type is the empty type `never`. (`void` would mean it returns, just without a useful value — different from never returning at all.)"
```

## never vanishes from a union

Because `never` is the empty set, adding it to a union contributes nothing — the union of "all strings" and "no values" is just "all strings." The compiler collapses `string | never` to `string`. You can watch it happen by giving a value the wrong type and reading which type the error names:

```console runnable
$ cat > absorb.ts <<'EOF'
type OnlyString = string | never
const x: OnlyString = 42
EOF

$ tsc --noEmit absorb.ts
absorb.ts(2,7): error TS2322: Type 'number' is not assignable to type 'string'.
```

`OnlyString` was written as `string | never`, yet the error says `42` is not assignable to `string` — the `never` dropped out entirely and the type *is* `string`. This absorption is quiet but it matters: it is why a conditional type that returns `never` in one branch effectively removes that case from the result, the mechanism the [[utility-types]] helpers `Exclude` and `NonNullable` are built on.

## never flows out, nothing flows in

`never` has a lopsided assignability, and it follows straight from "no values." Since `never` has no values, it is a subset of *every* type, so a `never` is assignable to anything. And since nothing is a member of `never`, no other type is assignable *to* it — only `never` itself:

```console runnable
$ cat > assign.ts <<'EOF'
declare const nothing: never
const asNumber: number = nothing
const asLabel: string = nothing
const bad: never = 42
EOF

$ tsc --noEmit assign.ts
assign.ts(4,7): error TS2322: Type '42' is not assignable to type 'never'.
```

The first two assignments pass: a `never` goes into a `number` or a `string` without complaint, because an empty set fits inside any set. The last fails — `42` cannot go into `never`, because `never` holds nothing, so there is no value you could ever put there. This one-way rule (`never` out to all, nothing in but `never`) is exactly what powers the exhaustiveness check.

```quiz
id: never-assignability
question: "Which assignment is a `TS2322` error?"
options:
  - text: "`const n: never = someString` — nothing is assignable to `never` except `never`"
    correct: true
  - "`const s: string = someNever` — a `never` is assignable to `string`"
  - "`const u: unknown = someNever`"
  - "`const n2: number = someNever`"
explain: "`never` is assignable to every type (it is the empty set, a subset of all), so assigning a `never` out always works. But no non-`never` value is assignable *to* `never`, so putting a string into a `never` is `TS2322`."
```

## never as the residue of narrowing

The place you will meet `never` most is at the end of narrowing. Take a value apart with guards until every member of its type is accounted for, and what is left in the final branch is `never` — because by then the value *can never happen*. Assigning that residue to a `never`-typed binding compiles exactly when nothing is left:

```console runnable
$ cat > residue.ts <<'EOF'
function handle(x: string | number): void {
  if (typeof x === "string") return
  if (typeof x === "number") return
  const residue: never = x
  console.log(residue)
}
handle("a")
EOF

$ tsc --noEmit residue.ts

$ echo "exit $?"
exit 0
```

After the two guards, `x` has been narrowed past both `string` and `number`, so in the last line it is `never`, and `const residue: never = x` is legal. The compile is clean — the residue really is empty. But watch what happens when a member is left unhandled. Add `boolean` to the union and guard only the first two:

```console runnable
$ cat > leftover.ts <<'EOF'
function handle(x: string | number | boolean): void {
  if (typeof x === "string") return
  if (typeof x === "number") return
  const residue: never = x
  console.log(residue)
}
EOF

$ tsc --noEmit leftover.ts
leftover.ts(4,9): error TS2322: Type 'boolean' is not assignable to type 'never'.
```

Now the residue is `boolean`, not `never` — a `boolean` can still reach that line because nothing handled it — and assigning it to `never` fails with `TS2322`, the error naming the exact case you forgot. That failure is not a nuisance; it is the compiler proving your handling is incomplete. Turning it into a reusable pattern is the whole of the next lesson, on exhaustiveness checks.

```mistakes
- **Confusing `never` with `void`.** `void` is a function that returns, with no useful value; `never` is one that does not return at all. A throwing helper is `never`.
- **Expecting a throwing `function` declaration to infer `never`.** It infers `void` for backward compatibility. Annotate `: never` to get the no-return behavior.
- **Thinking `string | never` is some special pair.** The `never` is absorbed; the type is exactly `string`. An empty set adds nothing to a union.
- **Trying to store a value in a `never`.** Nothing is assignable to `never`. If you need that, the type is wrong — you probably want `unknown`.
```

## Practice

```task
id: never-assignability-task
title: Pin down which direction never assigns
goal: |
  Work in `~/lab/the-top-and-bottom/never`. Write `flow.ts` that declares `declare const nothing: never`, assigns it to a `number` binding and to a `boolean` binding (both legal), and confirm the file compiles clean with `tsc --noEmit flow.ts` — proof that `never` is assignable to every type.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/never
hints:
  - 'Use `declare const nothing: never` so you have a `never` value without producing one.'
  - 'Assign it to `const a: number = nothing` and `const b: boolean = nothing`.'
  - 'A clean `tsc --noEmit` prints nothing; add `&& echo clean`.'
checks:
  - name: never assigns out to any type and the file compiles clean
    run: cd /home/learner/lab/the-top-and-bottom/never && tsc --noEmit flow.ts && echo clean
    expect: clean
  - name: It assigns a never value to a concrete type
    run: cd /home/learner/lab/the-top-and-bottom/never && grep -qE 'nothing:[[:space:]]*never' flow.ts && grep -qE 'number[[:space:]]*=[[:space:]]*nothing' flow.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-top-and-bottom/never
  cat > flow.ts <<'EOF'
  declare const nothing: never
  const a: number = nothing
  const b: boolean = nothing
  EOF
  tsc --noEmit flow.ts && echo clean
```

```task
id: never-infer-task
title: Infer never from a function that never returns
goal: |
  Still in `~/lab/the-top-and-bottom/never`, write `panic.ts` that exports an **arrow** function `panic` taking a `string` and always throwing an `Error` with it. Emit a declaration file and confirm the compiler inferred the return type `never` — the `.d.ts` must contain `=> never`.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/never
hints:
  - 'Write it as an arrow: `export const panic = (m: string) => { throw new Error(m) }`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly panic.ts`.'
  - 'Read `panic.d.ts`; an arrow that always throws infers `never`, so it shows `=> never`.'
checks:
  - name: The inferred return type is never
    run: cd /home/learner/lab/the-top-and-bottom/never && tsc --declaration --emitDeclarationOnly panic.ts && grep -q '=> never' panic.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-top-and-bottom/never
  cat > panic.ts <<'EOF'
  export const panic = (m: string) => {
    throw new Error(m)
  }
  EOF
  tsc --declaration --emitDeclarationOnly panic.ts
  cat panic.d.ts
```
