---
id: let-const-and-var
title: "let, const and var"
summary: "JavaScript has three ways to declare a variable, and modern code uses two of them: `const` for a binding that never changes, and `let` for one that must. The third, `var`, is still legal and still common in old code. It differs in three ways that caused real bugs for twenty years. It is function-scoped, it is hoisted to the top as `undefined`, and it can be redeclared. This lesson shows why `const` is the default, when to use `let`, and what makes `var` a trap."
minutes: 20
objectives:
  - "Reach for `const` first and `let` only when a value must be reassigned"
  - "Explain that `const` fixes the binding, not the contents of an object"
  - "Name the three ways `var` differs: function scope, hoisting, and redeclaration"
  - "Read the errors the compiler gives for reassigning a `const` and leaking a block"
  - "Explain the temporal dead zone for `let` and `const`"
sources:
  - title: "TypeScript Handbook: Variable Declarations"
    url: https://www.typescriptlang.org/docs/handbook/variable-declarations.html
  - title: "MDN: const"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/const
  - title: "MDN: let"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/let
resources:
  - title: "MDN: var"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/var
    kind: reference
    note: "The full behaviour of the keyword to avoid, with function scope and hoisting spelled out. Read it so you recognise the bugs in old code, not so you write new `var`."
  - title: "MDN: Temporal dead zone"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/let#temporal_dead_zone_tdz
    kind: docs
    note: "Why a `let` or `const` cannot be read before its declaration line, even though the name is already reserved in the scope. It explains the error you will see in this lesson."
---

## const by default

The rule is short. Declare everything with `const`, and switch to `let` only when you have to reassign. A `const` binding cannot be pointed at a new value, and the compiler holds you to it:

```console runnable
$ mkdir -p ~/lab/variables-and-operators/declarations

$ cd ~/lab/variables-and-operators/declarations

$ cat > max.ts <<'EOF'
const max = 100
max = 200
EOF

$ tsc --noEmit max.ts
max.ts(2,1): error TS2588: Cannot assign to 'max' because it is a constant.
```

`TS2588` is the compiler refusing the reassignment. Most variables never change after they are set, so most variables should be `const`. It is a promise, checked by the compiler, that the name points at the same value for its whole life. That makes code easier to read, because when you see `const`, you know the binding will not change under you.

When a value has to change, use `let`:

```console runnable
$ cat > count.ts <<'EOF'
let count = 1
count = count + 1
console.log(count)
EOF

$ node count.ts
2
```

Prefer `const`, and use `let` only for a counter, an accumulator or a value you build up across a loop. If you never reassign it, it should be `const`.

```quiz
id: lcv-default
question: "What is the rule of thumb for choosing between `const` and `let`?"
options:
  - text: "Use `const` by default, and `let` only when the binding must be reassigned"
    correct: true
  - "Use `let` by default, and `const` only for numbers"
  - "Use `var` for globals and `let` for everything else"
  - "They are interchangeable, so pick whichever reads better"
explain: "`const` is the default because most bindings never change, and a `const` says so and is enforced. `let` is for bindings that are reassigned, such as counters and accumulators."
```

## const fixes the binding, not the contents

A common misreading is that `const` makes the value immutable. It does not. It fixes the *binding*, the link between the name and the value. If the value is an object, you can still change what is inside it. You cannot point the name at a different object:

```console runnable
$ cat > obj.ts <<'EOF'
const user = { name: "duck" }
user.name = "goose"
console.log(user.name)
user = { name: "swan" }
EOF

$ tsc --noEmit obj.ts
obj.ts(4,1): error TS2588: Cannot assign to 'user' because it is a constant.
```

Line 2, `user.name = "goose"`, is fine: it mutates a property of the object the binding already points at. Line 4, `user = { name: "swan" }`, is the error: it tries to rebind `user` to a new object. Drop that last line and the mutation runs:

```console runnable
$ cat > obj2.ts <<'EOF'
const user = { name: "duck" }
user.name = "goose"
console.log(user.name)
EOF

$ node obj2.ts
goose
```

So `const` fixes the name, not what is inside the object. To make the contents read-only too, use `readonly` and `as const`, which later lessons cover.

## Why var is avoided: scope

Everything above used `const` and `let`, which are *block-scoped*. A variable belongs to the `{ }` block it is declared in and nowhere else. `var` is *function-scoped*, so it ignores blocks entirely. That difference is the first reason `var` is avoided.

A `let` declared in a block does not exist outside it, and the compiler knows it:

```console runnable
$ cat > scope.ts <<'EOF'
{
  let secret = 42
}
console.log(secret)
EOF

$ tsc --noEmit scope.ts
scope.ts(4,13): error TS2304: Cannot find name 'secret'.
```

`secret` lives only inside its braces, so by line 4 the name is gone, and `TS2304` means the compiler cannot find it. That is what you want, a variable visible only where it is meant to be. Now the same code with `var`:

```console runnable
$ cat > leak.ts <<'EOF'
{
  var leaked = 42
}
console.log(leaked)
EOF

$ node leak.ts
42
```

The `var` leaked out of its block. Function scope means `var` ignores the braces, so a variable you meant to keep local is visible, and writable, across the whole function. This is a common source of bugs, and block scoping fixes it.

## Why var is avoided: hoisting and the TDZ

The second reason is *hoisting*. A `var` declaration is moved to the top of its function, so you can read the name before the line that declares it and get `undefined` instead of an error:

```console runnable
$ cat > hoist.ts <<'EOF'
console.log(greeting)
var greeting = "hi"
EOF

$ node hoist.ts
undefined
```

Reading a variable before it is set and silently getting `undefined` hides typos and ordering mistakes. With `strict` on, tsc reports this read as TS2454, but at runtime nothing complains. `let` and `const` close the hole at runtime too. The name is still reserved for the whole block, but the stretch before its declaration is the *temporal dead zone*, where reading it is an error rather than `undefined`:

```console runnable
$ cat > tdz.ts <<'EOF'
console.log(greeting)
let greeting = "hi"
EOF

$ tsc --noEmit tdz.ts
tdz.ts(1,13): error TS2448: Block-scoped variable 'greeting' used before its declaration.
tdz.ts(1,13): error TS2454: Variable 'greeting' is used before being assigned.
```

The compiler catches it before the program runs. Run the same code anyway and the runtime agrees, throwing `ReferenceError: Cannot access 'greeting' before initialization`. Either way you hear about the mistake instead of silently getting `undefined`, so the temporal dead zone turns a hoisting bug into a clear error.

```quiz
id: lcv-hoisting
question: "At runtime, what do you get when you read a `var` before the line that declares it?"
options:
  - text: "`undefined`: the declaration is hoisted but the assignment is not"
    correct: true
  - "A `ReferenceError`: the name does not exist yet"
  - "`null`: the variable is declared but empty"
  - "The value it will be assigned later"
explain: "`var` hoists the declaration to the top of the function and leaves the value `undefined` until the assignment runs. Reading it early is silent at runtime, which is why `let` and `const` have the temporal dead zone instead. With `strict` on, tsc also reports the early read as TS2454."
```

## Why var is avoided: redeclaration

The third reason is redeclaration. `var` lets you declare the same name twice in one scope without complaint, so a second `var x` silently replaces the first. `let` and `const` forbid it:

```console runnable
$ cat > redeclare.ts <<'EOF'
let dup = 1
let dup = 2
EOF

$ tsc --noEmit redeclare.ts
redeclare.ts(1,5): error TS2451: Cannot redeclare block-scoped variable 'dup'.
redeclare.ts(2,5): error TS2451: Cannot redeclare block-scoped variable 'dup'.
```

`TS2451` flags both declarations. In a large function, an accidental second `var` with the same name would overwrite the first with no warning. `let` and `const` make it an error, so the mistake shows up immediately.

```mistakes
- **Using `let` where `const` would do.** If a binding is never reassigned, make it `const`. A `let` suggests to the reader that the value changes, which is misleading when it does not.
- **Thinking `const` freezes an object.** `const` fixes the binding, not the contents. `const u = { x: 0 }; u.x = 1` is fine. Use `readonly` and `as const` for deep immutability.
- **Writing new `var`.** There is no reason to in modern code. Its function scope, hoisting and redeclaration are all traps that `let` and `const` fixed. Read `var` in old code, but never write it.
- **Reading a `let` or `const` above its declaration.** That is the temporal dead zone, and it throws a `ReferenceError` rather than giving `undefined`. Declare before you use.
```

## Practice

```task
id: lcv-fix-reassign
title: Pick the right keyword
goal: |
  Work in `~/lab/variables-and-operators/declarations`. Write `tally.ts` that computes a running total of the numbers `10`, `20`, and `30`:

  - a `const` named `rate` set to `2`,
  - a `let` named `total` that starts at `0` and has each of the three numbers (times `rate`) added to it in turn,

  then prints `total`. Because `total` is reassigned and `rate` is not, only `total` may be `let`. The output must be:

  ```
  120
  ```
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/declarations
hints:
  - '`rate` never changes, so it is `const`. `total` is built up, so it is `let`.'
  - 'Add each value with `total += n * rate`, or `total = total + n * rate`.'
  - '(10 + 20 + 30) * 2 is 120.'
checks:
  - name: The running total is correct
    run: cd /home/learner/lab/variables-and-operators/declarations && node tally.ts
    expect: '120'
  - name: rate is declared const
    run: cd /home/learner/lab/variables-and-operators/declarations && grep -Eq 'const +rate' tally.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/variables-and-operators/declarations
  cat > tally.ts <<'EOF'
  const rate = 2
  let total = 0
  for (const n of [10, 20, 30]) {
    total += n * rate
  }
  console.log(total)
  EOF
  node tally.ts
```

```task
id: lcv-catch-const
title: Let the compiler catch a reassignment
goal: |
  Still in `~/lab/variables-and-operators/declarations`, write `frozen.ts` that declares `const limit = 5` and then, on the next line, tries to reassign it with `limit = 6`. This is a real mistake: a `const` cannot be rebound.

  Run `tsc --noEmit frozen.ts`, capture the output into `report.txt`, and confirm the compiler reported `TS2588`.
setup: |
  mkdir -p /home/learner/lab/variables-and-operators/declarations
hints:
  - 'Write `const limit = 5` then `limit = 6` on the next line.'
  - 'Capture both streams: `tsc --noEmit frozen.ts > report.txt 2>&1`.'
  - 'tsc exits non-zero on the error, so add `|| true` if you chain.'
checks:
  - name: The compiler flagged the constant reassignment
    run: cd /home/learner/lab/variables-and-operators/declarations && grep -q 'TS2588' report.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/variables-and-operators/declarations
  cat > frozen.ts <<'EOF'
  const limit = 5
  limit = 6
  EOF
  tsc --noEmit frozen.ts > report.txt 2>&1 || true
  cat report.txt
```
