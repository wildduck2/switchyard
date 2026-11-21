---
id: user-defined-type-guards
title: "User-defined type guards"
summary: "A user-defined type guard is a function whose return type is a type predicate, written `x is T` instead of `boolean`. The compiler trusts it and narrows the value wherever the function returns true. This lesson writes guards for primitives and for object unions, shows why a plain `boolean` helper narrows nothing and reads the predicate the compiler records in a declaration file. It also shows that the compiler never checks the body against the claim, so a guard that lies crashes at runtime, the same way a bad assertion does."
minutes: 25
objectives:
  - "Write a function whose return type is a type predicate, `x is T`"
  - "Use a guard to narrow a value inside an `if` branch"
  - "Explain why a helper that returns `boolean` narrows nothing"
  - "Write a guard for an object union"
  - "Recognize that the compiler trusts a guard body without checking it"
sources:
  - title: "TypeScript Handbook: Using type predicates"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#using-type-predicates
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
  - title: "TypeScript Handbook: The in operator narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-in-operator-narrowing
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The chapter this module extends. Built-in narrowing with `typeof`, `===`, `in` and `instanceof` covers most cases. A user-defined guard is for a check the compiler has no built-in form for."
  - title: "MDN: in operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/in
    kind: reference
    note: "The runtime operator behind property-based guards. `\"meow\" in pet` is a real check that also narrows the type in TypeScript."
---

## The problem a guard solves

The compiler narrows a union on its own when you use a check it understands, such as `typeof`, `===`, `in` or `instanceof`, as [[narrowing]] showed. Sometimes the check you need lives in a function instead, such as a reusable `isUser`, a validator that inspects three fields or a test the built-in operators cannot express in one line. If you write that check as an ordinary function returning `boolean`, the call runs, but the compiler learns nothing from its result. A *user-defined type guard* fixes that. It is a function you mark so that the compiler narrows the value when the function returns `true`.

The mark is the return type. Instead of `boolean`, you write a *type predicate*, `x is T`, where `x` is the name of a parameter and `T` is the type you claim it has.

```console runnable
$ mkdir -p ~/lab/type-guards-and-assertions/user-defined-type-guards

$ cd ~/lab/type-guards-and-assertions/user-defined-type-guards

$ cat > basic.ts <<'EOF'
function isString(x: unknown): x is string {
  return typeof x === "string"
}
const vals: unknown[] = ["duck", 42, true]
for (const v of vals) {
  if (isString(v)) {
    console.log(v.toUpperCase())
  }
}
EOF

$ tsc --noEmit basic.ts

$ node basic.ts
DUCK
```

`isString` returns a boolean at runtime, because its body is `typeof x === "string"`. The `x is string` return type adds a message for the compiler, which says that when this returns true, the argument is a `string`. So inside `if (isString(v))`, `v` is no longer `unknown` but `string`, and `v.toUpperCase()` type-checks. Only `"duck"` passes the check at runtime, so only `DUCK` prints.

## Why a plain boolean narrows nothing

Make the return type a plain `boolean` instead, and the same body stops narrowing. The call still runs, but the compiler learns nothing from its result:

```console runnable
$ cat > wrong.ts <<'EOF'
function looksLikeString(x: unknown): boolean {
  return typeof x === "string"
}
const u: unknown = "hi"
if (looksLikeString(u)) {
  console.log(u.toUpperCase())
}
EOF

$ tsc --noEmit --strict wrong.ts
wrong.ts(6,15): error TS18046: 'u' is of type 'unknown'.
```

`TS18046` says that inside the `if`, `u` is still `unknown`, because `boolean` tells the compiler nothing about `u`. The body is the same as in `isString`, and only the return type differs. The predicate, not the code, carries the narrowing. Change `boolean` to `x is string` and the error disappears.

```quiz
id: udtg-predicate-vs-boolean
question: "Two functions have the same body `return typeof x === \"string\"`. One is typed `(x: unknown): boolean`, the other `(x: unknown): x is string`. What is the difference?"
options:
  - text: "Only the second narrows the argument to `string`, because a predicate tells the compiler what a true result means"
    correct: true
  - "The second runs faster, because the compiler skips the check"
  - "The first is invalid, because a type check must return a predicate"
  - "There is no difference, because the return type is only documentation"
explain: "A type predicate `x is string` tells the compiler to narrow the argument in the true branch. A plain `boolean` result tells it nothing, so the argument keeps its original type."
```

## A guard for an object union

Guards are most useful on object unions, where you want one reusable test for which member a value is. Write the predicate over the union type and return a check that tells the members apart:

```console runnable
$ cat > pet.ts <<'EOF'
type Cat = { kind: "cat"; meow: () => string }
type Dog = { kind: "dog"; bark: () => string }
function isCat(a: Cat | Dog): a is Cat {
  return a.kind === "cat"
}
function speak(pet: Cat | Dog): string {
  if (isCat(pet)) {
    return pet.meow()
  }
  return pet.bark()
}
console.log(speak({ kind: "cat", meow: () => "mrr" }))
console.log(speak({ kind: "dog", bark: () => "woof" }))
EOF

$ tsc --noEmit pet.ts

$ node pet.ts
mrr
woof
```

In the `if` branch `pet` is `Cat`, so `pet.meow()` is allowed. After the `if`, which returns, the compiler narrows the other way, to `Dog`, so `pet.bark()` is allowed there. The guard wraps a one-line discriminant check in a named function you can reuse anywhere a `Cat | Dog` needs splitting. The value has to arrive as the union, here as a parameter. A `const pet: Cat | Dog` initialized with a cat is already narrowed to `Cat` by its assignment, so its `else` branch would be `never`.

## The compiler records the predicate

A type predicate is part of the function's public type, so it survives into a declaration file. Emit one and read it:

```console runnable
$ cat > num.ts <<'EOF'
function isNumber(x: unknown): x is number {
  return typeof x === "number"
}
EOF

$ tsc --declaration --emitDeclarationOnly num.ts

$ cat num.d.ts
declare function isNumber(x: unknown): x is number;
```

The `.d.ts` keeps `x is number`, not `boolean`. That matters when you publish a library, because consumers get the narrowing along with the yes or no answer. A guard is as much a part of your API as the types it narrows.

## The compiler trusts you

A guard has the same catch as a type assertion. The compiler checks that the predicate is well formed, meaning `string` is a real type and `x` is a parameter. It does not check that the body proves the claim. You can write a guard whose body is a lie, and it compiles:

```console runnable
$ cat > lie.ts <<'EOF'
function isString(x: unknown): x is string {
  return typeof x === "number"
}
const v: unknown = 42
if (isString(v)) {
  console.log(v.toUpperCase())
}
EOF

$ tsc --noEmit --strict lie.ts

$ echo "exit $?"
exit 0
```

The guard claims `x is string` but tests for a number. The compiler says nothing, because it takes the predicate on trust. Now run it:

```console runnable
$ node lie.ts
```
```text
TypeError: v.toUpperCase is not a function
```

`42` passed the backwards check, so the compiler treated `v` as a `string`, but a number has no `toUpperCase`. A guard is a promise, like `as`. The compiler narrows on your word, and if the word is wrong, the bug shows up at runtime. So the body of a guard must check the type its predicate names. Keep the guard small enough to read at a glance, so you can see that the check and the claim match.

```quiz
id: udtg-trust
question: "Does the compiler verify that a guard's body proves its `x is T` predicate?"
options:
  - text: "No, because it trusts the predicate, so a guard that checks the wrong thing still compiles"
    correct: true
  - "Yes, because a body that does not prove the type is a compile error"
  - "Only under `strict`, because strict mode checks guard bodies"
  - "Only for primitive types, because the compiler can test those itself"
explain: "A type predicate is a promise, like an assertion. The compiler checks that the predicate is well formed but not that the body supports it, so a wrong guard compiles and crashes at runtime wherever a caller trusted the narrowing."
```

```mistakes
- **Returning `boolean` and expecting narrowing.** A helper typed `(x): boolean` runs but narrows nothing, and the value keeps its union type. Write the predicate `x is T` as the return type.
- **A guard body that does not match the predicate.** The compiler does not check it. `x is string` with a body testing for a number compiles and crashes callers. Keep the body honest and small.
- **Naming a non-parameter in the predicate.** `x is T` must name a parameter of the function, or `this` in a method. A predicate about any other expression is a syntax error.
- **Writing a guard when a built-in check would do.** Inside one function, a plain `typeof`, `in` or `instanceof` already narrows. A guard is worth writing when the check is reused or too complex for one operator.
```

## Practice

```task
id: udtg-filter-strings
title: Write a guard and narrow with it
goal: |
  Work in `~/lab/type-guards-and-assertions/user-defined-type-guards`. Write `guard.ts` with a type guard `isString(x: unknown): x is string`, then loop over the array `["duck", 7, "go", null]` typed as `unknown[]` and print the uppercase of each value the guard accepts, one per line.

  The output must be exactly:

  ```
  DUCK
  GO
  ```
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/user-defined-type-guards
hints:
  - 'The return type is `x is string`, not `boolean`.'
  - 'Inside `if (isString(it))`, `it` is a `string`, so `it.toUpperCase()` is allowed.'
  - 'Type the array as `unknown[]` so the guard has something to narrow.'
checks:
  - name: The guard narrows and only strings print, uppercased
    run: cd /home/learner/lab/type-guards-and-assertions/user-defined-type-guards && node guard.ts
    expect: |
      DUCK
      GO
  - name: The function uses a type predicate, not a boolean return
    run: cd /home/learner/lab/type-guards-and-assertions/user-defined-type-guards && grep -q 'x is string' guard.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/user-defined-type-guards
  cat > guard.ts <<'EOF'
  function isString(x: unknown): x is string {
    return typeof x === "string"
  }
  const items: unknown[] = ["duck", 7, "go", null]
  for (const it of items) {
    if (isString(it)) {
      console.log(it.toUpperCase())
    }
  }
  EOF
  node guard.ts
```

```task
id: udtg-declaration
title: Confirm the predicate reaches the declaration file
goal: |
  Still in `~/lab/type-guards-and-assertions/user-defined-type-guards`, write `kind.ts` that exports a guard `isNumber(x: unknown): x is number`. Emit a declaration file and confirm the compiler kept the predicate: the `.d.ts` must say `x is number`, not `boolean`.
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/user-defined-type-guards
hints:
  - 'Mark the function `export` so it appears in the `.d.ts`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly kind.ts`.'
  - 'Read `kind.d.ts`, which should contain `x is number`.'
checks:
  - name: The declaration keeps the type predicate
    run: cd /home/learner/lab/type-guards-and-assertions/user-defined-type-guards && tsc --declaration --emitDeclarationOnly kind.ts && grep -q 'x is number' kind.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/user-defined-type-guards
  cat > kind.ts <<'EOF'
  export function isNumber(x: unknown): x is number {
    return typeof x === "number"
  }
  EOF
  tsc --declaration --emitDeclarationOnly kind.ts
  cat kind.d.ts
```
