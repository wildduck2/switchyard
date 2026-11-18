---
id: never-the-bottom
title: "never, the bottom"
summary: "`never` is the empty type, the type with no values, at the bottom of the type hierarchy. Reading it as \"this can never happen\" explains each place where it appears: the return type of a function that throws or loops forever, a union with its last member removed and a value narrowed until no case is left. This lesson shows the compiler inferring `never` and shows `never` disappearing from a union. It also shows that `never` is assignable to every type while nothing else is assignable to `never`, the rule behind the exhaustiveness check in the exhaustiveness-checks lesson."
minutes: 25
objectives:
  - "Read `never` as the empty type, which no value has"
  - "See the compiler infer `never` as the return type of a function that never returns"
  - "See `never` disappear from a union"
  - "Explain that `never` is assignable to every type, but only `never` is assignable to `never`"
  - "Recognize `never` as the type of a value after narrowing has ruled out every case"
sources:
  - title: "TypeScript Handbook: Narrowing (The never type)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-never-type
  - title: "TypeScript Handbook: More on Functions (never)"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#never
  - title: "MDN: throw"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/throw
resources:
  - title: "TypeScript 2.0 Release Notes: The never type"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-0.html#the-never-type
    kind: reference
    note: "The release notes that introduced `never`. They list its rules. `never` is assignable to every type, and only `never` is assignable to `never`. An arrow function or function expression whose end cannot be reached is inferred to return `never`, and a union leaves `never` out."
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
    kind: docs
    note: "The handbook chapter on functions. Its section on other types covers `void`, `object`, `unknown`, `never` and `Function`, so you can read the `void` and `never` return types side by side."
---

## The type with no values

Every type is a set of values. `string` is the set of all strings, and `boolean` is the set `{ true, false }`. The literal type `"cat"` is the set with one element, `{ "cat" }`. Follow that down, and you reach the empty set, a type that no value belongs to. That is `never`, the *bottom type*. `unknown` sits at the top as the type of every value, and `never` sits at the bottom as the type of no value.

A type with no values sounds useless, but it is how the compiler says that something can never happen, and that shows up in more places than you might expect. To read `never` in any of them, translate it back to that phrase.

## A function that never returns

If a function always throws or loops forever, it never gives a value back to its caller. Its return type is not `undefined`, because the function does not return `undefined`. It does not return at all, and the type for that is `never`. Emit a declaration file to see the compiler infer it:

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

`--declaration --emitDeclarationOnly` writes `infer.d.ts` with the type of each export and no `.js` file, and `cat` prints it. Both functions return `never`. `fail` always throws and `forever` never leaves its loop, so neither reaches the point of returning. The set of values that they return is empty, so the return type is the empty type. This is useful at compile time. When a helper returns `never`, the compiler can treat the code after a call to it as unreachable and narrow types there, but only when the `never` is written out, as the end of this section shows.

The compiler infers `never` here because `fail` and `forever` are arrow functions. It infers `never` for an arrow function or a function expression whose end cannot be reached. A `function` declaration with no `return` statement is inferred as `void` instead, even when it always throws. So when you write a throwing helper as a `function` declaration, annotate `never` yourself:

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

`annotated.d.ts` shows the `never` from the annotation. The annotation also changes how the compiler reads a call. It treats a call as one that never returns only when the function has an explicit `never` return type, and the inferred `never` of an arrow function does not count. Here is a function that rules out `undefined` with the inferred `fail`:

```console runnable
$ cat > size.ts <<'EOF'
import { fail } from "./infer"

function size(x: string | undefined): number {
  if (x === undefined) fail("no value")
  return x.length
}
EOF

$ tsc --noEmit size.ts
size.ts(5,10): error TS18048: 'x' is possibly 'undefined'.
```

The position `(5,10)` points at `x` in `x.length`. The `fail` from `infer.ts` returns `never` only by inference, so the compiler assumes that the call can return, and `x` can still be `undefined` on the last line. Import the annotated version instead:

```console runnable
$ cat > size.ts <<'EOF'
import { fail } from "./annotated"

function size(x: string | undefined): number {
  if (x === undefined) fail("no value")
  return x.length
}
EOF

$ tsc --noEmit size.ts

$ echo "exit $?"
exit 0
```

Now `tsc` exits with `0`. The explicit `: never` tells the compiler that control does not come back from `fail`, so after the `if`, `x` is a `string`. Annotate `: never` on every helper of this kind, such as an `assertNever`, a `panic` or a wrapper around `process.exit`.

```quiz
id: never-return
question: "What is the return type of `const boom = () => { throw new Error() }`?"
options:
  - text: "`never`, because the function cannot return, so the set of values that it returns is empty"
    correct: true
  - "`void`, because the function has no `return` statement"
  - "`undefined`, because a function without a `return` gives `undefined`"
  - "`Error`, because the function throws an `Error`"
explain: "An arrow function that always throws never reaches a return, so its return type is the empty type `never`. `void` would mean that the function returns without a useful value, which is different from not returning at all. A `function` declaration that always throws is the exception, and the compiler infers `void` for it."
```

## `never` disappears from a union

Because `never` is the empty set, adding it to a union adds no values. The union of all strings and no values is all strings, so the compiler reduces `string | never` to `string`. You can see it by giving a value the wrong type and reading which type the error names:

```console runnable
$ cat > absorb.ts <<'EOF'
type OnlyString = string | never
const x: OnlyString = 42
EOF

$ tsc --noEmit absorb.ts
absorb.ts(2,7): error TS2322: Type 'number' is not assignable to type 'string'.
```

The position `(2,7)` points at `x`. `OnlyString` was written as `string | never`, yet the error says that `number`, the widened type of `42`, is not assignable to `string`, with no mention of `never`. The `never` dropped out, and the type is `string`. This rule matters for conditional types. A conditional type that gives `never` in one branch removes that case from the result, and `Exclude` and `Extract` in the standard library are built this way. [[utility-types]] covers them.

## `never` is assignable to every type

Assignment with `never` works in one direction, and the rule follows from its having no values. A type with no values is a subset of every type, so a `never` is assignable to any type. No value is a member of `never`, so no other type is assignable to it, not even `any`. Only `never` itself is:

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

The first two assignments pass. A `never` goes into a `number` or a `string` without an error, because the empty set fits inside every set. The last line fails at `(4,7)`, the variable `bad`. `42` cannot go into `never`, because `never` holds no values, so there is no value that you could put there. This one-way rule is what makes the exhaustiveness check in the exhaustiveness-checks lesson work.

```quiz
id: never-assignability
question: "Given `someString: string` and `someNever: never`, which assignment is a `TS2322` error?"
options:
  - text: "`const n: never = someString`, because only `never` is assignable to `never`"
    correct: true
  - "`const s: string = someNever`, because a `never` cannot hold a string"
  - "`const u: unknown = someNever`, because `unknown` and `never` are opposites"
  - "`const n2: number = someNever`, because `never` and `number` share no values"
explain: "`never` is the empty set, a subset of every type, so a `never` is assignable to every type. No other type is assignable to `never`, so putting a string into a `never` is `TS2322`."
```

## `never` after narrowing

You will meet `never` most often at the end of narrowing. Rule out the members of a value's type with checks until none is left, and the value in the final branch is `never`, because by then it can never happen. Assigning that value to a variable typed `never` compiles only when no member is left:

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

After the two checks, `string` and `number` are both ruled out, so on the line `const residue: never = x`, `x` is `never`, and the assignment is legal. `tsc` exits with `0`, because nothing is left. Now leave a member unhandled. Add `boolean` to the union and keep only the first two checks:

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

Now `x` is `boolean` on that line, not `never`, because a `boolean` can still reach it. Assigning it to `never` fails with `TS2322` at `(4,9)`, the variable `residue`, and the error names the case that you forgot. The error is useful, because it shows that your handling is incomplete. The exhaustiveness-checks lesson turns it into a pattern that you can reuse.

```mistakes
- **Confusing `never` with `void`.** A function typed `void` returns, without a useful value. A function typed `never` does not return at all, so a helper that always throws returns `never`.
- **Expecting a throwing `function` declaration to infer `never`.** The compiler infers `void` for a `function` declaration with no `return` statement. Annotate `: never` to get the no-return behavior.
- **Treating `string | never` as a special pair.** The union drops the `never`, so the type is `string`. An empty set adds nothing to a union.
- **Trying to store a value in a `never`.** Nothing is assignable to `never`. If you need to store a value there, the type is wrong, and you probably want `unknown`.
```

## Practice

```task
id: never-assignability-task
title: Pin down which direction never assigns
goal: |
  Work in `~/lab/the-top-and-bottom/never`. Write `flow.ts` with `declare const nothing: never`, and assign `nothing` to a `number` variable and to a `boolean` variable. Both assignments are legal, because `never` is assignable to every type.

  `flow.ts` must type-check with `tsc --noEmit flow.ts`, and the check looks for `nothing: never` and `number = nothing` in it.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/never
hints:
  - '`declare const nothing: never` gives you a `never` value without producing one.'
  - 'Assign it with `const a: number = nothing` and `const b: boolean = nothing`.'
  - 'A successful `tsc --noEmit` prints nothing. Add `&& echo clean` to see that it passed.'
checks:
  - name: A never value is assignable to other types, so the file type-checks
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
  Work in `~/lab/the-top-and-bottom/never`. Write `panic.ts`, which exports an arrow function `panic` that takes a `string` and always throws an `Error` with it. Emit a declaration file with `tsc --declaration --emitDeclarationOnly panic.ts`.

  The check emits the declaration file, and `panic.d.ts` must contain `=> never`, the return type that the compiler inferred.
setup: |
  mkdir -p /home/learner/lab/the-top-and-bottom/never
hints:
  - 'Write it as an arrow: `export const panic = (m: string) => { throw new Error(m) }`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly panic.ts`.'
  - 'Read `panic.d.ts`. An arrow function that always throws is inferred to return `never`, so the file shows `=> never`.'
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
