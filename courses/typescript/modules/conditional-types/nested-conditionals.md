---
id: nested-conditionals
title: "Nested conditionals"
summary: "A single conditional makes a two-way choice. To choose among more types, you nest one conditional in the false branch of another and build an `if / else if / else` chain at the type level. `T extends string ? \"string\" : T extends number ? \"number\" : \"object\"` reads top to bottom: the first condition that holds wins, and the final bare type is the catch-all `else`. This lesson builds a `TypeName<T>` ladder, reads which rung each argument lands on and explains the rule that makes the chain predictable. Order matters, because the compiler stops at the first matching branch."
minutes: 23
objectives:
  - "Chain conditionals in the false branch to make a many-way choice"
  - "Read a nested conditional as a top-to-bottom `if / else if / else`"
  - "Predict which branch an argument lands on"
  - "Order conditions from most specific to least specific"
  - "Recognize the final bare type as the catch-all else"
sources:
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
resources:
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The primitive and object types the ladder tests against. Each condition in a nested conditional is an ordinary type test against one of these types."
  - title: "MDN: if...else"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/if...else
    kind: docs
    note: "The runtime `if / else if / else` that a nested conditional mirrors. Both take the first branch that matches."
---

## Chaining in the false branch

A conditional type chooses between two types. To choose among three or more, you put another conditional in the false branch of the first. After the `:`, where the else type would go, you write a whole new `T extends ... ? ... : ...`, and you keep going. The result is a ladder of types that reads like `if / else if / else`:

```console runnable
$ mkdir -p ~/lab/conditional-types

$ cd ~/lab/conditional-types

$ cat > typename.ts <<'EOF'
type TypeName<T> =
  T extends string ? "string" :
  T extends number ? "number" :
  T extends boolean ? "boolean" :
  T extends undefined ? "undefined" :
  T extends Function ? "function" :
  "object"

const a: TypeName<string> = "x"
const b: TypeName<() => void> = "x"
const c: TypeName<{ id: 1 }> = "x"
EOF

$ tsc --noEmit typename.ts
typename.ts(9,7): error TS2322: Type '"x"' is not assignable to type '"string"'.
typename.ts(10,7): error TS2322: Type '"x"' is not assignable to type '"function"'.
typename.ts(11,7): error TS2322: Type '"x"' is not assignable to type '"object"'.
```

Read the three errors as the answers the ladder gave. `TypeName<string>` matched the first condition, so it is `"string"`. `TypeName<() => void>` failed the `string`, `number`, `boolean` and `undefined` tests and matched `Function`, so it is `"function"`. `TypeName<{ id: 1 }>` matched nothing and fell through to the bare `"object"` at the bottom, the catch-all. Writing one condition per line, with the else on the last line, is the usual layout, because it keeps the ladder readable.

```quiz
id: nc-structure
question: "In `T extends A ? X : T extends B ? Y : Z`, what is `Z`?"
options:
  - text: "The result when `T` is neither `A` nor `B`, the final else"
    correct: true
  - "The result when `T` is both `A` and `B`"
  - "A syntax error, because a conditional allows only one `:`"
  - "The same as `X`"
explain: "The second conditional sits in the false branch of the first. `Z` is its else branch, the value when neither condition held. The chain reads as `if A then X, else if B then Y, else Z`."
```

## First match wins, so order matters

The compiler walks the ladder top to bottom and stops at the first condition that holds. That makes the order a real decision: a broad condition placed early catches arguments that you meant a later, narrower condition to handle. Put the specific tests first and the general ones last.

Take a test for an array and a test for an object. Every array is an object, so `T extends object` is true for arrays too. If you write the object test first, the array branch can never be reached:

```text
// WRONG: object catches arrays before the array test runs
type Kind<T> = T extends object ? "object" : T extends unknown[] ? "array" : "other"

// RIGHT: test the narrower array shape first
type Kind<T> = T extends unknown[] ? "array" : T extends object ? "object" : "other"
```

Order the tests from most specific to least specific: arrays before objects, literal types before their primitives and special cases before general ones. A runtime `if / else if` chain needs the same care, and getting it wrong causes the same bug, a branch that is never reached because an earlier one always matches first.

## The bare type is the else

The last line of the ladder has no `? :`, because `TypeName` ends with a plain `"object"`. That bare type is the else, the type used when every condition above it was false. Every nested conditional ends in one, because the innermost conditional still needs a false branch, and that branch is a plain type rather than another test. When you read a ladder, the final bare type means "none of the above."

Keep ladders short. Two or three rungs are clear, but a ladder with ten rungs is a sign that the logic needs a different tool, such as an indexed-access lookup or a mapped type. The avoiding-conditional-soup lesson at the end of this module covers both.

```mistakes
- **Ordering a broad condition before a narrow one.** `T extends object` matches arrays, so an `array` branch after it is never reached. Test the specific shape first.
- **Forgetting the final else.** The innermost conditional still needs a false branch. A ladder always ends in a bare catch-all type.
- **Expecting more than one branch to apply.** The compiler stops at the first match. Later conditions never see an argument that an earlier one already matched.
- **Building a ladder with ten rungs.** Past a few rungs the chain is hard to read. Switch to a lookup or a mapped type instead of nesting further.
```

## Practice

```task
id: nc-ladder
title: Build a classification ladder
goal: |
  Work in `~/lab/conditional-types`. Write `kind.ts` with a nested conditional `Kind<T>` that returns `"array"` when `T` is an array, otherwise `"function"` when `T` is a `Function`, otherwise `"object"` when `T` is an `object`, otherwise `"primitive"`. Order the conditions so each is reachable.

  Add three constants that pin down the branches and must all type-check:

  ```
  const a: Kind<number[]> = "array"
  const f: Kind<() => void> = "function"
  const p: Kind<string> = "primitive"
  ```

  The file must type-check cleanly, so `tsc --noEmit kind.ts && echo clean` prints:

  ```
  clean
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'Test `T extends unknown[]` before `T extends object`, because every array is also an object.'
  - 'Then test `T extends Function`, then `T extends object`, and end with the bare `"primitive"` else. A function is also an object, so `Function` must come before `object`.'
  - 'If the file type-checks, each argument landed on the branch you expected.'
checks:
  - name: The ladder classifies each argument correctly
    run: cd /home/learner/lab/conditional-types && tsc --noEmit kind.ts && echo clean
    expect: clean
  - name: It is a nested conditional with a bare else
    run: cd /home/learner/lab/conditional-types && grep -q 'T extends unknown\[\]' kind.ts && grep -q '"primitive"' kind.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > kind.ts <<'EOF'
  type Kind<T> =
    T extends unknown[] ? "array" :
    T extends Function ? "function" :
    T extends object ? "object" :
    "primitive"

  const a: Kind<number[]> = "array"
  const f: Kind<() => void> = "function"
  const p: Kind<string> = "primitive"
  EOF
  tsc --noEmit kind.ts
  echo clean
```

```task
id: nc-order-bug
title: Find the unreachable branch
goal: |
  Still in `~/lab/conditional-types`, reproduce a bug where the object test comes before the array test, so `Thing<number[]>` gets the wrong answer. Write `broken.ts` with `Thing<T> = T extends object ? "object" : T extends unknown[] ? "array" : "other"` and a line `const bug: Thing<number[]> = "array"` that states the intended answer.

  Run `tsc --noEmit broken.ts` and confirm that it fails. The error shows that the misordered ladder resolved `Thing<number[]>` to `"object"`, not `"array"`:

  ```
  broken.ts(2,7): error TS2322: Type '"array"' is not assignable to type '"object"'.
  ```
setup: |
  mkdir -p /home/learner/lab/conditional-types
hints:
  - 'An array is assignable to `object`, so the first condition claims it.'
  - 'The error shows the branch that the broken order produced.'
  - 'The fix in real code is to test `unknown[]` before `object`.'
checks:
  - name: The misordered ladder resolves the array to object
    run: cd /home/learner/lab/conditional-types && tsc --noEmit broken.ts 2>&1 | grep -q "type '\"object\"'" && echo ok
    expect: ok
solution: |
  cd ~/lab/conditional-types
  cat > broken.ts <<'EOF'
  type Thing<T> = T extends object ? "object" : T extends unknown[] ? "array" : "other"
  const bug: Thing<number[]> = "array"
  EOF
  tsc --noEmit broken.ts
```
