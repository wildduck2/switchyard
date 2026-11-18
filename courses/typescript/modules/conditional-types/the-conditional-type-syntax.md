---
id: the-conditional-type-syntax
title: "The conditional-type syntax"
summary: "A conditional type picks one of two types based on a test, written `T extends U ? X : Y`. Read it as the ternary `?:` at the type level, where the condition is not a boolean but an assignability question: is `T` assignable to `U`? If it is, the type resolves to the `X` branch, and if not, to `Y`. This lesson writes the form, reads which branch the compiler took from the resolved type it prints in an error and pins down what `extends` means here: assignability, the same test the compiler runs everywhere else."
minutes: 24
objectives:
  - "Write a conditional type `T extends U ? X : Y`"
  - "Read `extends` in a conditional as an assignability test, not inheritance"
  - "Force the compiler to print which branch a conditional resolved to"
  - "Resolve a conditional both ways by changing the type argument"
  - "Explain why a conditional is useful only over a type parameter"
sources:
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: reference
    note: "A conditional type is useful only over a type parameter, and this chapter covers type parameters. Here `T` is the type being tested."
  - title: "MDN: Conditional (ternary) operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Conditional_operator
    kind: docs
    note: "The runtime `cond ? a : b`, whose shape a conditional type borrows. The resemblance is deliberate, but the condition is a type test, and nothing runs."
---

## A ternary for types

You already know the conditional operator in ordinary code: `cond ? a : b` evaluates `a` when `cond` is true and `b` when it is false. TypeScript uses the same shape at the type level. A *conditional type* chooses between two types based on a test:

```text
T extends U ? X : Y
```

Read it as a question: is `T` assignable to `U`? If yes, the type is `X`, and if no, the type is `Y`. The `?` and `:` are the same punctuation as the runtime ternary, but everything here happens at compile time, and nothing is left in the output. The condition `T extends U` is not a boolean. It is an *assignability test*.

Write one over a type parameter and resolve it both ways by changing the argument:

```console runnable
$ mkdir -p ~/lab/conditional-types

$ cd ~/lab/conditional-types

$ cat > syntax.ts <<'EOF'
type IsString<T> = T extends string ? "yes" : "no"
const a: IsString<string> = "no"
const b: IsString<number> = "yes"
EOF

$ tsc --noEmit syntax.ts
syntax.ts(2,7): error TS2322: Type '"no"' is not assignable to type '"yes"'.
syntax.ts(3,7): error TS2322: Type '"yes"' is not assignable to type '"no"'.
```

You cannot print a type at runtime, so to read what a conditional resolved to, you force it into an error, the same trick [[keyof-and-indexed-access]] used. Line 2 assigns `"no"` to `IsString<string>`, and the compiler says it expected `"yes"`, which tells you that `IsString<string>` took the true branch. Line 3 assigns `"yes"` to `IsString<number>` and is told that `"no"` was expected. That is the false branch, because `number` is not assignable to `string`. The same definition gives two answers, chosen by the argument.

```quiz
id: ct-reads
question: "How do you read `T extends U ? X : Y`?"
options:
  - text: "If `T` is assignable to `U`, the type is `X`, and otherwise it is `Y`"
    correct: true
  - "If `T` inherits from the class `U`, the type is `X`, and otherwise `Y`"
  - "It runs `X` when `T` equals `U` at runtime, else `Y`"
  - "It is a syntax error unless `T` and `U` are classes"
explain: "A conditional type is a ternary at the type level. The condition `T extends U` is an assignability test, and a true result selects the `X` branch while a false result selects `Y`. No code runs, because the compiler resolves it."
```

## extends here means assignable

The word `extends` has several jobs in TypeScript. On an interface it means inheritance, and in a generic constraint such as `<T extends U>` it bounds a parameter. In a conditional type it asks the plain assignability question: could a value of type `T` be used where a `U` is expected? A literal type passes that test against its wider type:

```console runnable
$ cat > assignable.ts <<'EOF'
type Check = 1 extends number ? "assignable" : "not"
const c: Check = "not"
EOF

$ tsc --noEmit assignable.ts
assignable.ts(2,7): error TS2322: Type '"not"' is not assignable to type '"assignable"'.
```

`1 extends number` is true, because the literal `1` is assignable to `number`. So `Check` is `"assignable"`, and the compiler rejects the `"not"` stored in `c`. No class is involved, since `1` is a number literal type and `number` is a primitive type. The test goes one way only: `1 extends number` holds, but `number extends 1` does not, because not every `number` is the literal `1`. Every conditional in this module asks the same question: is the left side assignable to the right side?

## A conditional needs a type parameter

A conditional with both sides fixed is pointless. The compiler resolves it at once to one branch, so you could have written that branch yourself:

```text
type Always = string extends string ? "a" : "b"   // always "a"
```

A conditional becomes useful when the condition tests a type parameter that is not known until the type is used, as `IsString<T>` above does. Each time someone writes `IsString<SomeType>`, the compiler substitutes the argument, runs the test and resolves to a branch. A conditional type is a small function from a type to a type, and the type parameter is its input. Filtering, extracting and transforming types all build on this, with the type parameters that [[generics]] covers.

```mistakes
- **Reading `extends` as class inheritance.** In a conditional it is an assignability test. `"a" extends string` is true because the literal type is assignable to `string`, and no class is involved.
- **Thinking the condition is a boolean you compute.** It is a type relationship the compiler checks. You cannot put `&&` or a runtime value in it.
- **Writing a conditional with no type parameter.** `string extends string ? X : Y` resolves at once to `X`. A conditional is worth writing only when it tests a type parameter that changes from one use to the next.
- **Expecting the branch to run.** Both branches are types. The `:` does not execute anything. The compiler keeps one type and discards the other.
```

## Practice

```task
id: ct-write-first
title: Write and resolve a conditional
goal: |
  Work in `~/lab/conditional-types`. Write `isarray.ts` with a conditional type `IsArray<T> = T extends unknown[] ? true : false`. Then add two constants that pin down both branches: `const yes: IsArray<number[]> = true` and `const no: IsArray<string> = false`.

  The file must type-check cleanly, which shows that `IsArray<number[]>` resolved to `true` and `IsArray<string>` to `false`. Then `tsc --noEmit isarray.ts && echo clean` prints:

  ```
  clean
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'The test is `T extends unknown[]`, true for any array type.'
  - 'An array type such as `number[]` is assignable to `unknown[]`, and a plain `string` is not.'
  - 'If the file type-checks, each conditional resolved to the branch you expected.'
checks:
  - name: The conditional resolves both ways and the file type-checks
    run: cd /home/learner/lab/conditional-types && tsc --noEmit isarray.ts && echo clean
    expect: clean
  - name: It uses a conditional type over a type parameter
    run: 'cd /home/learner/lab/conditional-types && grep -q ''T extends unknown\[\] ? true : false'' isarray.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > isarray.ts <<'EOF'
  type IsArray<T> = T extends unknown[] ? true : false
  const yes: IsArray<number[]> = true
  const no: IsArray<string> = false
  EOF
  tsc --noEmit isarray.ts
  echo clean

```

```task
id: ct-read-branch
title: Read which branch was taken
goal: |
  Still in `~/lab/conditional-types`, write `branch.ts` with a conditional `Label<T> = T extends boolean ? "flag" : "value"` and a line `const x: Label<boolean> = "value"` that stores the wrong label on purpose.

  Run `tsc --noEmit branch.ts` and confirm that the error prints the branch the conditional resolved to:

  ```
  branch.ts(2,7): error TS2322: Type '"value"' is not assignable to type '"flag"'.
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - '`boolean extends boolean` is true, so `Label<boolean>` is the true branch, `"flag"`.'
  - 'Assigning `"value"` forces the compiler to print what it expected.'
  - 'The expected type in the error is the resolved branch.'
checks:
  - name: The error reveals the resolved true branch
    run: cd /home/learner/lab/conditional-types && tsc --noEmit branch.ts 2>&1 | grep -q "type '\"flag\"'" && echo ok
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > branch.ts <<'EOF'
  type Label<T> = T extends boolean ? "flag" : "value"
  const x: Label<boolean> = "value"
  EOF
  tsc --noEmit branch.ts
```
