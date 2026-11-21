---
id: if-else-and-blocks
title: if, else and blocks
summary: "The `if`/`else` statement branches a program on a condition, and a pair of braces makes a block, a scope of its own where a `const` or `let` exists. TypeScript follows those branches. Inside an `if` that tests a value, it narrows the value's type, so a `string | number` becomes `string` where you checked for a string. This lesson writes the branches, shows that block scope keeps names local, and shows the compiler following your condition to a narrower type."
minutes: 20
objectives:
  - "Branch with `if`, `else if` and `else`"
  - "Use a block `{ }` as a scope, and see a `const` stay local to it"
  - "Read how a condition narrows a union type inside its branch"
  - "Know that you cannot use a union value as one of its members until you check it"
sources:
  - title: "MDN: if...else"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/if...else
  - title: "MDN: block statement"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/block
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
resources:
  - title: "TypeScript Handbook: typeof narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#typeof-type-guards
    kind: docs
    note: "How a `typeof` test inside an `if` tells the compiler which member of a union you have. It is the mechanism behind the narrowing in this lesson, and its own module covers it in full."
  - title: "MDN: Scope"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Scope
    kind: reference
    note: "What a scope is and why a name declared in a block does not leak out of it, which is what makes `const` and `let` block-scoped."
---

## Branching with if and else

An `if` statement runs its block only when its condition is truthy. Add `else if` for more conditions and a final `else` for everything left over. The branches are tried top to bottom, and the first one that matches wins:

```console runnable
$ mkdir -p ~/lab/control-flow/if-else

$ cd ~/lab/control-flow/if-else

$ cat > grade.ts <<'EOF'
function grade(score: number): string {
  if (score >= 90) {
    return "A"
  } else if (score >= 80) {
    return "B"
  } else {
    return "C or below"
  }
}
console.log(grade(95))
console.log(grade(85))
console.log(grade(70))
EOF

$ node grade.ts
A
B
C or below
```

`grade(95)` takes the first branch. `grade(85)` fails the first test, because `85 >= 90` is false, and takes the second. `grade(70)` fails both and lands in `else`. Order matters. The branches are checked in sequence, so a `score` of `95` never reaches the `>= 80` test, because the function has already returned. The condition in the parentheses is converted to a boolean by the truthiness rules, so for a string, `if (name)` tests whether `name` is non-empty, not whether it exists.

## A block is a scope

The braces after an `if` are a *block*, and a block is a scope. A `const` or `let` declared inside it cannot be seen outside. Read such a name after the block closes and the compiler stops you before the program runs:

```console runnable
$ cat > blockscope.ts <<'EOF'
if (true) {
  const secret = 42
}
console.log(secret)
EOF

$ tsc --noEmit blockscope.ts
blockscope.ts(4,13): error TS2304: Cannot find name 'secret'.
```

`secret` exists only between the braces. By line 4 it is gone, so the compiler reports `TS2304: Cannot find name 'secret'`, meaning the name is out of scope. This is why `const` and `let` are called block-scoped. They live until the end of the nearest enclosing `{ }`. A block can also stand on its own, with no `if` in front, to limit a scope, but you will mostly meet blocks as the bodies of `if` statements, loops and functions.

## A condition narrows a type

In TypeScript, an `if` does more than control flow. When a condition tests what type a value is, the compiler *narrows* the value inside the branch, which means it knows which member of a union you are holding there. Without the test, you can use only what every member of the union has in common:

```console runnable
$ cat > nonarrow.ts <<'EOF'
function bad(x: string | number): number {
  return x.length
}
EOF

$ tsc --noEmit nonarrow.ts
nonarrow.ts(2,12): error TS2339: Property 'length' does not exist on type 'string | number'.
  Property 'length' does not exist on type 'number'.
```

`x` could be a `string` or a `number`, and only `string` has `.length`, so using it on the union is `TS2339`. The second line of the error names the member that lacks it: `.length` does not exist on `number`. Now guard the access with a `typeof` test, and inside the branch the type narrows to `string`:

```console runnable
$ cat > narrow.ts <<'EOF'
function describe(x: string | number): string {
  if (typeof x === "string") {
    return "text of length " + x.length
  }
  return "number " + x.toFixed(1)
}
console.log(describe("duck"))
console.log(describe(3))
EOF

$ node narrow.ts
text of length 4
number 3.0
```

Inside the `if`, `x` is a `string`, so `x.length` is allowed. After the `if` returns, the only possibility left is `number`, so `x.toFixed(1)`, a number method, is allowed there without another test. The compiler followed the branches and knew what `x` was in each one. [[narrowing]] covers this in depth. For now, notice that an ordinary `if` also works on types.

```quiz
id: cf-ib-narrow-type
question: "Inside `if (typeof x === \"string\") { ... }` where `x` is typed `string | number`, what is the type of `x` in that block?"
options:
  - text: "`string`, because the test narrowed the union to that member"
    correct: true
  - "`string | number`, because a declared type never changes"
  - "`number`, because the test removes the member it names"
  - "`any`, because the compiler stops checking inside a type test"
explain: "A `typeof` test inside an `if` narrows the value in that branch. Once the test proves `x` is a string, the compiler types it `string` there, so string-only members like `.length` become available."
```

```quiz
id: cf-ib-scope
question: "A `const` is declared inside an `if` block. Where can you use it?"
options:
  - text: "Only inside that block, because `const` and `let` are block-scoped"
    correct: true
  - "Anywhere in the function, like a parameter"
  - "Anywhere in the file, because a block does not create a scope"
  - "Only after the `if` ends, once its value is set"
explain: "Braces make a scope. A `const` or `let` declared in a block lives only until the closing brace, and using the name outside is `TS2304: Cannot find name`."
```

```mistakes
- **Reading a block-scoped name outside its block.** A `const` inside an `if` is gone after the closing brace. Declare it in the outer scope if you need it later.
- **Ordering `if`/`else if` wrong.** The first truthy branch wins, so put the most specific test first. A broad test above a narrow one makes the narrow one unreachable.
- **Using a union member before you check it.** `x.length` on a `string | number` is `TS2339`. Narrow it with a `typeof` test, or another check, first.
- **Relying on truthiness when you mean a specific value.** `if (count)` is false for `0`. If `0` is valid, test `if (count !== undefined)` or similar.
```

## Practice

```task
id: cf-ib-grade
title: Branch into three grades
goal: |
  Work in `~/lab/control-flow/if-else`. Write `grade.ts` with a function `grade(score: number)` that returns `"A"` for a score of 90 or more, `"B"` for 80 to 89, and `"C or below"` for anything less, using `if`/`else if`/`else`. Print `grade(91)`, `grade(83)` and `grade(50)`:

  ```
  A
  B
  C or below
  ```
setup: |
  mkdir -p /home/learner/lab/control-flow/if-else
hints:
  - 'Test the highest threshold first: `if (score >= 90)`.'
  - 'The `else if (score >= 80)` branch only runs when the first test failed.'
  - 'The final `else` needs no condition.'
checks:
  - name: The three scores map to the three grades
    run: cd /home/learner/lab/control-flow/if-else && node grade.ts
    expect: |
      A
      B
      C or below
solution: |
  cd ~/lab/control-flow/if-else
  cat > grade.ts <<'EOF'
  function grade(score: number): string {
    if (score >= 90) {
      return "A"
    } else if (score >= 80) {
      return "B"
    } else {
      return "C or below"
    }
  }
  console.log(grade(91))
  console.log(grade(83))
  console.log(grade(50))
  EOF
  node grade.ts
```

```task
id: cf-ib-narrow
title: Narrow a union in a branch
goal: |
  Still in `~/lab/control-flow/if-else`, write `describe.ts` with a function `describe(x: string | number)` that returns `"text of length N"` when `x` is a string (using `x.length`) and `"number N.N"` when it is a number (using `x.toFixed(1)`). Guard the string branch with `typeof x === "string"`. Print `describe("hello")` then `describe(2)`:

  ```
  text of length 5
  number 2.0
  ```
setup: |
  mkdir -p /home/learner/lab/control-flow/if-else
hints:
  - 'Inside `if (typeof x === "string")`, `x` is a `string`, so `x.length` is allowed.'
  - 'After the `if` returns, the only type left is `number`, so `x.toFixed(1)` works with no further check.'
  - 'Concatenate with `+`.'
checks:
  - name: Each type takes its own branch
    run: cd /home/learner/lab/control-flow/if-else && node describe.ts
    expect: |
      text of length 5
      number 2.0
  - name: The string branch is guarded by a typeof test
    run: cd /home/learner/lab/control-flow/if-else && grep -q 'typeof x' describe.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/control-flow/if-else
  cat > describe.ts <<'EOF'
  function describe(x: string | number): string {
    if (typeof x === "string") {
      return "text of length " + x.length
    }
    return "number " + x.toFixed(1)
  }
  console.log(describe("hello"))
  console.log(describe(2))
  EOF
  node describe.ts
```
