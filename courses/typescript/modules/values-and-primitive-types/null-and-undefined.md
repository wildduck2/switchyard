---
id: null-and-undefined
title: Null, undefined and void
summary: "Two primitives mean \"nothing\": `undefined`, the value a thing has when it was never set, and `null`, the empty you assign on purpose. The difference matters, and so does one compiler option — `strictNullChecks` — which decides whether `null` and `undefined` are allowed everywhere (the old, dangerous default) or kept out of a type until you opt in with a union. This lesson also covers `void`, the return type of a function that gives nothing back, and `??`, the operator that defaults only on nothing."
minutes: 25
objectives:
  - Tell `undefined` (never set) from `null` (deliberately empty)
  - Explain what `strictNullChecks` changes about every type
  - Allow nothing explicitly with a `| null` or `| undefined` union
  - Read `void` as the return type of a function that returns nothing
  - Default a value only when it is null or undefined, with `??`
sources:
  - title: "TypeScript Handbook: null and undefined"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#null-and-undefined
  - title: "tsconfig reference: strictNullChecks"
    url: https://www.typescriptlang.org/tsconfig/#strictNullChecks
  - title: "MDN: Nullish coalescing (??)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Nullish_coalescing
resources:
  - title: "tsconfig reference: strict"
    url: https://www.typescriptlang.org/tsconfig/#strict
    kind: reference
    note: "The umbrella `strict` flag that turns on `strictNullChecks` along with the rest of the strict family. Read what the one switch buys you; every project in this course has it on."
  - title: "MDN: Optional chaining (?.)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Optional_chaining
    kind: docs
    note: "`?.`, the companion to `??` — reach into a value that might be null or undefined and get `undefined` back instead of a crash. The two pair up constantly once a value is allowed to be absent."
---

## Two kinds of nothing

JavaScript has two primitives for "no value," and they are not the same.

**`undefined`** is what a value is when nothing has set it. A declared-but-unassigned variable, a property that is not there, a function that returns nothing — all `undefined`:

```console runnable
$ mkdir -p ~/lab/values-and-primitive-types/nullish

$ cd ~/lab/values-and-primitive-types/nullish

$ cat > undef.ts <<'EOF'
let notYetSet
console.log(notYetSet)
const obj = { a: 1 }
console.log(obj.b)
function doesNothing() {}
console.log(doesNothing())
EOF

$ node undef.ts
undefined
undefined
undefined
```

**`null`** is different: it is a value you assign *on purpose* to mean "deliberately empty." Nothing produces `null` on its own — it is always a choice. The common convention is to let `undefined` mean "absent" and use `null` only when you want to say "this is intentionally set to nothing," though many codebases simply pick one and stick to it.

They are distinct primitives, and you check for them differently: `value === undefined`, `value === null`, or `value == null` (the one sensible use of loose `==`, which matches both).

```quiz
id: null-which-nothing
question: "A function has no `return` statement. What does calling it produce?"
options:
  - text: "`undefined`"
    correct: true
  - "`null`"
  - "`0`"
  - An error
explain: "A function that returns nothing returns `undefined` — the \"never set\" nothing. `null` is only ever produced by assigning it deliberately; nothing hands it to you automatically."
```

## strictNullChecks: the option that changes every type

Here is the most important compiler option you will meet early. Without `strictNullChecks`, `null` and `undefined` are members of *every* type — you can put `null` into a `string`, a `number`, anything — and the compiler says nothing. That was TypeScript's original behaviour, and it let the single most common runtime crash ("cannot read property of undefined") slip straight through. Its inventor called the null reference his "billion dollar mistake."

Turning `strictNullChecks` on (it is part of `strict`) fixes this. Now `string` means a string and *only* a string:

```console runnable
$ cat > assign.ts <<'EOF'
let greeting: string = "duck"
greeting = null
EOF

$ tsc --noEmit --strict assign.ts
assign.ts(2,1): error TS2322: Type 'null' is not assignable to type 'string'.
```

With the same file and `strictNullChecks` turned off, the compiler accepts it silently:

```console runnable
$ tsc --noEmit --strict --strictNullChecks false assign.ts

$ echo "exit $?"
exit 0
```

That silence is the bug. Under strict checks, the error is the compiler forcing you to decide: is `greeting` ever allowed to be nothing? If yes, you say so explicitly. Every project in this course — and every project you should start — has `strictNullChecks` on.

## Allowing nothing on purpose

When a value genuinely can be absent, you widen its type with a **union** — `string | null` or `string | undefined` — which says "a string, or nothing":

```console runnable
$ cat > union.ts <<'EOF'
let middle: string | null = null
middle = "Quentin"
middle = null
EOF

$ tsc --noEmit --strict union.ts

$ echo "exit $?"
exit 0
```

Now `null` is allowed, because you declared it allowed. This is the whole point of strict null checking: nothing is nullable by accident, only by declaration. Once a value is `string | null`, the compiler makes you handle the `null` case before you use it as a string — the business of [[narrowing]]. Unions themselves open up in [[unions-and-literals]].

## void: a function that returns nothing

`void` is the return type of a function that does not return a useful value. The compiler infers it for any function with no `return` (or a bare `return`):

```console runnable
$ cat > voidfn.ts <<'EOF'
function logLine(msg: string) {
  console.log(msg)
}
EOF

$ tsc --declaration --emitDeclarationOnly --strict voidfn.ts

$ cat voidfn.d.ts
declare function logLine(msg: string): void;
```

`logLine` returns `void`. At runtime the value is `undefined`, but the *type* `void` carries an extra meaning: "this function is called for its effect, not its result — do not use what it returns." You will annotate callbacks and event handlers `void` all the time; [[functions-as-types]] goes into why `void` is not quite the same as `undefined` in a return position.

## ?? defaults only on nothing

You saw that `||` falls back on any falsy value. Often that is too eager — you want a default only when the value is actually *missing*, not when it is `0` or `""`. That is `??`, the nullish coalescing operator: it returns the right side only when the left is `null` or `undefined`:

```console runnable
$ cat > nullish.ts <<'EOF'
console.log(0 ?? 99)
console.log("" ?? "x")
console.log(null ?? "fallback")
console.log(undefined ?? "fallback")
EOF

$ node nullish.ts
0

fallback
fallback
```

`0 ?? 99` is `0` — zero is a real value, not nothing, so no fallback. `"" ?? "x"` is `""` (the blank line). Only `null` and `undefined` trigger the right side. Compare that to `||`, where `0 || 99` would be `99`. Reach for `??` when `0`, `""`, and `false` are legitimate values you want to keep, and `||` only when any falsy value should fall back.

```quiz
id: null-nullish
question: "What does `0 ?? 99` evaluate to, and why?"
options:
  - text: "`0` — `??` only falls back on `null` or `undefined`, and `0` is neither"
    correct: true
  - "`99`, because `0` is falsy"
  - "`0`, because `??` never falls back"
  - It is a syntax error
explain: "`??` defaults only when the left side is null or undefined. `0` is a real value, so it is kept. That is the difference from `||`, where `0 || 99` is `99` because `0` is falsy."
```

```mistakes
- **Starting a project without `strictNullChecks`.** Off, `null` and `undefined` hide in every type and crash you at runtime. Keep `strict` on; it includes this check.
- **Treating `null` and `undefined` as interchangeable.** They are distinct primitives with a convention behind them: `undefined` is absent, `null` is deliberately empty. Check with `=== null`, `=== undefined`, or `== null` for both.
- **Using `||` when `0` or `\"\"` is a valid value.** `count || 10` turns a real `0` into `10`. Use `count ?? 10` so only missing values default.
- **Reading a possibly-null value without checking.** Under strict checks the compiler stops you. Narrow it first with an `if` or `?.` — covered in [[narrowing]].
```

## Practice

```task
id: null-union-default
title: A nullable value with a real default
goal: |
  Work in `~/lab/values-and-primitive-types/nullish`. Write `nickname.ts` with a function `greet(nick: string | null)` that prints `Hi, <nick>!` — but when `nick` is `null`, it must use `"friend"` instead. Use `??` so that an empty string is still treated as a real (if odd) name.

  Call `greet(null)` then `greet("Spark")` and print:

  ```
  Hi, friend!
  Hi, Spark!
  ```
setup: |
  mkdir -p /home/learner/lab/values-and-primitive-types/nullish
hints:
  - 'The parameter type is `string | null`.'
  - 'Inside, `const name = nick ?? "friend"` defaults only on null/undefined.'
  - 'Then print `` `Hi, ${name}!` ``.'
checks:
  - name: A null nickname defaults, a real one is kept
    run: cd /home/learner/lab/values-and-primitive-types/nullish && node nickname.ts
    expect: |
      Hi, friend!
      Hi, Spark!
  - name: The code uses the nullish operator, not ||
    run: cd /home/learner/lab/values-and-primitive-types/nullish && grep -q '??' nickname.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/values-and-primitive-types/nullish
  cat > nickname.ts <<'EOF'
  function greet(nick: string | null) {
    const name = nick ?? "friend"
    console.log(`Hi, ${name}!`)
  }
  greet(null)
  greet("Spark")
  EOF
  node nickname.ts
```

```task
id: null-strict-catch
title: Let strict null checks catch a bug
goal: |
  Still in `~/lab/values-and-primitive-types/nullish`, write `caught.ts` that declares `let label: string` assigned `"ok"`, then on the next line assigns `null` to `label`. This is a real bug — a `string` should not hold `null`.

  Run `tsc --noEmit --strict caught.ts`, capture its output into `err.txt`, and confirm the compiler reported `TS2322`.
setup: |
  mkdir -p /home/learner/lab/values-and-primitive-types/nullish
hints:
  - 'Declare `let label: string = "ok"`, then `label = null`.'
  - 'Capture both streams: `tsc --noEmit --strict caught.ts > err.txt 2>&1`.'
  - 'tsc exits non-zero on an error, so add `|| true` if you chain.'
checks:
  - name: strict null checks flagged the null assignment
    run: cd /home/learner/lab/values-and-primitive-types/nullish && grep -q 'TS2322' err.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/values-and-primitive-types/nullish
  cat > caught.ts <<'EOF'
  let label: string = "ok"
  label = null
  EOF
  tsc --noEmit --strict caught.ts > err.txt 2>&1 || true
  cat err.txt
```
