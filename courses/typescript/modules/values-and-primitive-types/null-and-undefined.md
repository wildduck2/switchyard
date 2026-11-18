---
id: null-and-undefined
title: Null, undefined and void
summary: "Two primitives mean \"nothing\": `undefined`, the value of something that was never set, and `null`, the empty value you assign on purpose. The compiler option `strictNullChecks` decides whether `null` and `undefined` are allowed in every type, as they were in early TypeScript, or kept out of a type until you add them with a union. This lesson also covers `void`, the return type of a function that gives nothing back, and `??`, the operator that supplies a default only for null and undefined."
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
    note: "The umbrella `strict` flag turns on `strictNullChecks` and the rest of the strict family. Read what the one switch gives you. Every project in this course has it on."
  - title: "MDN: Optional chaining (?.)"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Optional_chaining
    kind: docs
    note: "`?.` is the companion to `??`. It reaches into a value that might be null or undefined and gives `undefined` back instead of a crash. The two often appear together once a value is allowed to be absent."
---

## Two kinds of nothing

JavaScript has two primitives for "no value," and they are not the same.

**`undefined`** is the value of anything nothing has set. A declared but unassigned variable, a missing property and the result of a function with no return value are all `undefined`:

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

Under `tsc`, `obj.b` is an error, `TS2339`, because `b` is not part of the object's type. The file runs under `node` only to show what JavaScript gives back for a missing property.

**`null`** is a value you assign on purpose to mean "deliberately empty". JavaScript never uses it for something that was simply not set. It appears only where code chose it, yours or an API's, such as `"duck".match(/x/)`, which returns `null` when nothing matches. A common convention is to let `undefined` mean "absent" and use `null` only to say "this is set to nothing on purpose", though many codebases pick one of the two and use it everywhere.

They are distinct primitives, and you check for them with `value === undefined` or `value === null`. `value == null` matches both, and it is the one common use of loose `==`.

```quiz
id: null-which-nothing
question: "A function has no `return` statement. What does calling it produce?"
options:
  - text: "`undefined`"
    correct: true
  - "`null`"
  - "`0`"
  - An error
explain: "A function that returns nothing returns `undefined`, the \"never set\" kind of nothing. `null` appears only where code chooses to return or assign it."
```

## strictNullChecks: the option that changes every type

`strictNullChecks` is the most important compiler option you will meet early on. Without it, `null` and `undefined` are members of every type. You can put `null` into a `string`, a `number` or anything else, and the compiler says nothing. That was TypeScript's original behaviour, and it let one of the most common runtime crashes, "cannot read properties of undefined", slip straight through. Tony Hoare, who invented the null reference, later called it his "billion dollar mistake".

Turning on `strictNullChecks` fixes this. It is part of `strict`, which TypeScript 7 turns on by default. Now `string` means a string and only a string:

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

That silence is the bug. Under strict checks, the error makes you decide whether `greeting` is ever allowed to be nothing, and if it is, you say so explicitly. Every project in this course has `strictNullChecks` on, and so should every project you start.

## Allowing nothing on purpose

When a value can be absent, widen its type with a *union*, such as `string | null` or `string | undefined`, which says "a string, or nothing":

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

Now `null` is allowed, because you declared it. Under strict null checking, nothing can be null by accident, only by declaration. Once a value is `string | null`, the compiler makes you handle the `null` case before you use it as a string, which is what [[narrowing]] is about. [[unions-and-literals]] covers unions in full.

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

`logLine` returns `void`. At runtime the value is `undefined`, but the type `void` adds a meaning: this function is called for its effect, so do not use what it returns. You will often type callbacks and event handlers as returning `void`. [[functions-as-types]] explains why `void` is not quite the same as `undefined` in a return position.

## ?? defaults only on nothing

You saw that `||` falls back on any falsy value. Often that is too eager, because you want a default only when the value is missing, not when it is `0` or `""`. For that there is `??`, the nullish coalescing operator. It returns the right side only when the left is `null` or `undefined`:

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

`0 ?? 99` is `0`, because zero is a real value and needs no fallback. `"" ?? "x"` is `""`, the blank line. Only `null` and `undefined` trigger the right side. With `||`, `0 || 99` would be `99`. Use `??` when `0`, `""` and `false` are real values you want to keep, and `||` only when any falsy value should fall back.

```console runnable
$ tsc --noEmit nullish.ts
nullish.ts(1,13): error TS2869: Right operand of ?? is unreachable because the left operand is never nullish.
nullish.ts(2,13): error TS2869: Right operand of ?? is unreachable because the left operand is never nullish.
nullish.ts(3,13): error TS2871: This expression is always nullish.
nullish.ts(4,13): error TS2871: This expression is always nullish.
```

As with `||` in the last lesson, `tsc` rejects literals whose answer is fixed. `TS2869` says the right side of `0 ?? 99` can never be reached, because `0` is never nullish. `TS2871` says `null` and `undefined` are always nullish. In real code the left side of `??` is a variable that may or may not hold a value.

```quiz
id: null-nullish
question: "What does `0 ?? 99` evaluate to, and why?"
options:
  - text: "`0`: `??` only falls back on `null` or `undefined`, and `0` is neither"
    correct: true
  - "`99`: `0` is falsy"
  - "`0`: `??` never falls back"
  - It is a syntax error
explain: "`??` defaults only when the left side is null or undefined. `0` is a real value, so it is kept. That is the difference from `||`, where `0 || 99` is `99` because `0` is falsy."
```

```mistakes
- **Starting a project without `strictNullChecks`.** With it off, `null` and `undefined` hide in every type and crash the program at runtime. Keep `strict` on, since it includes this check.
- **Treating `null` and `undefined` as interchangeable.** They are distinct primitives with a convention behind them: `undefined` is absent, `null` is deliberately empty. Check with `=== null`, `=== undefined`, or `== null` for both.
- **Using `||` when `0` or `""` is a valid value.** `count || 10` turns a real `0` into `10`. Use `count ?? 10` so only missing values default.
- **Reading a possibly-null value without checking.** Under strict checks the compiler stops you. Narrow it first with an `if` or `?.`, covered in [[narrowing]].
```

## Practice

```task
id: null-union-default
title: A nullable value with a real default
goal: |
  Work in `~/lab/values-and-primitive-types/nullish`. Write `nickname.ts` with a function `greet(nick: string | null)` that prints `Hi, <nick>!`, but when `nick` is `null`, it must use `"friend"` instead. Use `??` so that an empty string is still treated as a real (if odd) name.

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
  Still in `~/lab/values-and-primitive-types/nullish`, write `caught.ts` that declares `let label: string` assigned `"ok"`, then on the next line assigns `null` to `label`. This is a real bug: a `string` should not hold `null`.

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
