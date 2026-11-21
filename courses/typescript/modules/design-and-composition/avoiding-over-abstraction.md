---
id: avoiding-over-abstraction
title: "Avoiding over-abstraction"
summary: "Abstraction is not free. Every generic parameter, interface and indirection is something that a reader has to hold in their head and that a future change has to route around, so keep it in proportion to the problem. This lesson puts a test to work. A type parameter earns its place only when it appears at least twice and ties input to output, so `firstOf<T>` is worth it, while a `logLength<T>` whose `T` appears once is pure ceremony. Over-generalizing all the way to `unknown` costs you just as much. Each verdict is shown against a real `tsc`."
minutes: 23
objectives:
  - "Name the cost of an abstraction, which is indirection, a wider type signature and harder change"
  - "Apply the rule that a type parameter should appear at least twice to be worth adding"
  - "Keep a generic when it links input to output, and drop it when it links nothing"
  - "Recognize premature generality, such as a `Container<T>` or an extra layer with one real use"
  - "Wait for the third concrete case before extracting a shared abstraction"
sources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
  - title: "TypeScript Handbook: Do's and Don'ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
resources:
  - title: "TypeScript Handbook: Guidelines for writing good generic functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#guidelines-for-writing-good-generic-functions
    kind: reference
    note: "The rule from the handbook itself, with the reasoning. If a type parameter appears in only one place, it is not relating anything, and it should be removed."
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
    kind: reference
    note: "The `extends` constraints that you reach for when a generic is warranted, so that the parameter carries the bound that it needs instead of widening to `unknown`."
---

## Abstraction has a price

It is tempting to read composition, dependency injection and generics as a license to abstract everything, and this module ends by pushing the other way. Every abstraction that you add has a cost, paid by every future reader and every future change.

- A generic parameter is one more variable to track through a signature.
- An interface is one more indirection between the call and the code that runs.
- A layer is one more hop to trace when something breaks.

When the abstraction buys you real flexibility or safety, that cost is worth it. When it does not, you have made the code harder to read and harder to change in exchange for nothing, which is the exact opposite of what abstraction is for.

The hard part is telling the two apart, because premature abstraction feels like good engineering while you are doing it. Generics are where it shows up most, and there is a sharp rule for them that you can check.

## A type parameter should appear at least twice

This is the guideline from the handbook. A type parameter exists to relate things, to say that the type that comes in is the type that goes out, or that two arguments have the same type. If a type parameter appears in only one place, it relates nothing, and it is pure ceremony. This one appears once.

```console runnable
$ mkdir -p ~/lab/design/abstract

$ cd ~/lab/design/abstract

$ cat > once.ts <<'EOF'
function logLength<T extends { length: number }>(x: T): void {
  console.log(x.length)
}

logLength("hello")
logLength([1, 2, 3])
EOF
```

These commands print nothing. Type-check the file.

```console
$ tsc --noEmit once.ts
```

`tsc` prints nothing and exits with `0`, so it compiles, and it works. But look at `T`. It appears only in the parameter, `x: T`, and nowhere in the return or anywhere else. `<T extends { length: number }>` does a job that `{ length: number }` alone would do, so the generic adds a name and a bound that relate to nothing. Strip it out, and the function behaves the same and is simpler to read.

```console runnable
$ cat > once-plain.ts <<'EOF'
function logLength(x: { length: number }): void {
  console.log(x.length)
}

logLength("hello")
logLength([1, 2, 3])
EOF
```

```console
$ tsx once-plain.ts
5
3
```

The calls and the output are the same. `"hello"` has a length of `5`, and `[1, 2, 3]` has a length of `3`, and `tsx once.ts` prints the same two lines. There is no type parameter to read, though. The generic version was abstraction with no payoff, because you paid the reading cost of `<T extends ...>` and got nothing that a plain parameter type would not give. The rule caught it. `T` appeared once, so it had to go.

```quiz
id: oa-twice
question: "By the rule that a type parameter must appear at least twice, why is `<T>` needless in `function logLength<T extends { length: number }>(x: T): void`?"
options:
  - text: "A plain `x: { length: number }` is identical and simpler, because `T` appears only in the parameter, so it relates nothing"
    correct: true
  - "`T` defaults to `any`, because it has no constraint"
  - "The constraint is illegal, because generics are not allowed to have constraints"
  - "The signature is invalid, because a function that returns `void` cannot be generic"
explain: "A type parameter is worth adding when it ties two positions together, such as an argument to the return, or one argument to another. Here `T` shows up only in `x: T` and relates nothing, so it is ceremony. Writing the constraint type directly gives the same function with less to read."
```

## Keep the generic when it links input to output

The rule cuts both ways. When a type parameter does appear twice and ties things together, it earns its place, and you should keep it. `firstOf` returns an element of the array that it was given, so the element type links the input to the output.

```console runnable
$ cat > good.ts <<'EOF'
function firstOf<T>(xs: T[]): T | undefined {
  return xs[0]
}

const n: number | undefined = firstOf([1, 2, 3])
const s: string | undefined = firstOf(["a", "b"])
console.log(n, s)
EOF
```

```console
$ tsx good.ts
1 a
```

`console.log` prints the first element of each array, separated by a space. Here `T` appears in the parameter, as `T[]`, and in the return, as `T | undefined`. That is the generic doing real work. Pass an array of numbers, and you get a `number | undefined`. Pass an array of strings, and you get a `string | undefined`. The type flows through. Try to avoid the generic by widening to `unknown`, and you lose exactly that link.

```console
$ cat > lost.ts <<'EOF'
function firstOf(xs: unknown[]): unknown {
  return xs[0]
}

const n = firstOf([1, 2, 3])
console.log(n.toFixed(2))
EOF

$ tsc --noEmit lost.ts
lost.ts(6,13): error TS18046: 'n' is of type 'unknown'.
```

Now `firstOf` forgets what it was given. The return is `unknown`, so `n.toFixed(2)` on line 6 is TS18046, because you cannot call a number method on `unknown` without checking it again. `tsx lost.ts` still prints `1.00`, because the value is a number at runtime. Only the compiler has lost track of its type.

Over-generalizing is its own kind of over-abstraction. `unknown` works for everything by being useless to the caller. The generic was the right amount of abstraction, neither too much nor too little, because it carried exactly the relationship that the function has. [[generics]] and [[generic-constraints-and-defaults]] cover writing generics well.

## Premature generality

The same instinct misfires beyond generic functions. Each of these adds a slot for variation that does not exist yet.

- A `Repository<T>` interface when the app stores exactly one kind of entity.
- A `Container<T>` wrapper around values that are only ever used directly.
- A plugin system with one plugin.
- An abstract base class with one subclass.

The tell is a generic parameter or an interface with a single real implementation and no second one in sight. You built the joint before there was anything to bend.

The reliable antidote is the *rule of three*. Write the concrete thing the first time, and write it again, duplicated, the second time. Only on the third real occurrence do you extract the abstraction, now that you can see what actually varies between the three. Two cases are not enough signal. The shared shape that you guess from two is usually wrong, and an abstraction fitted to the wrong axis is harder to remove than the duplication that it replaced. Waiting costs you a little copying, while abstracting early costs you a wrong abstraction that every future case has to be bent to fit. [[type-level-programming]] is powerful, and the same restraint applies there most of all. Reach for it when the problem sits at the type level, not because it is impressive.

## Proportion is what matters

None of this argues against abstraction, and the rest of the module argued for it. What matters is proportion. Composition, injection and generics are tools for managing real variation and real dependencies. Used on variation that exists, they make change safe. Used on variation that you imagined, they make change expensive and reading slow. Before you add a type parameter, an interface or a layer, ask what concrete problem it solves today. If you can answer, keep it. If the answer is that it might be useful later, that is the sound of over-abstraction, and the cheaper move is to wait until later comes.

```mistakes
- **Adding a type parameter that appears once.** It relates nothing and only widens the signature. Use the constraint type directly instead, and the function is identical and simpler.
- **Widening to `unknown` or `any` to dodge a generic.** That throws away the link from input to output that a generic would carry, and every caller has to check the type again. If the types are related, a generic is the right tool, not `unknown`.
- **Building a `Container<T>` or a `Repository<T>` with one real use.** A generic slot with a single implementation and no second one coming is variation that you imagined. Write the concrete type, and generalize when a real second case appears.
- **Abstracting on the second occurrence.** Two cases rarely reveal the true axis of variation, so the shared abstraction that you extract usually fits the wrong one. Wait for the third real case before you extract it.
- **Adding a layer for flexibility that nobody asked for.** An extra interface or indirection, added in case you swap something later, is a cost paid now for a benefit that may never come. Add the seam when the swap is real, not on speculation.
```

## Practice

```task
id: oa-drop-generic
title: Remove a type parameter that appears once
goal: |
  Work in `~/lab/design/task-drop`. The needlessly generic function `function count<T extends { length: number }>(x: T): number` returns `x.length`. Rewrite it without the type parameter, with the same behavior. In `count.ts`, write a function, `count(x: { length: number }): number`, that returns `x.length` and has no generics. Call it with `"hello"`, and log the result.

  One check confirms that `function count` is not followed by `<`, and prints `plain`. One runs `tsc --noEmit count.ts`, finds no errors, and prints `clean`. The last runs `tsx count.ts`, and must print exactly:

  ```
  5
  ```
setup: |
  mkdir -p /home/learner/lab/design/task-drop
hints:
  - 'In the original, `T` appears only in `x: T`, so it can be removed.'
  - 'Replace `x: T` with `x: { length: number }` and delete the `<T extends ...>` part.'
  - 'Return `x.length` and log `count("hello")`.'
checks:
  - name: The function has no type parameter
    run: 'cd /home/learner/lab/design/task-drop && grep -qE "function count\s*<" count.ts && echo generic || echo plain'
    expect: plain
  - name: It constrains on the length shape and type-checks
    run: 'cd /home/learner/lab/design/task-drop && tsc --noEmit count.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
  - name: It still counts the length
    run: 'cd /home/learner/lab/design/task-drop && tsx count.ts'
    expect: '5'
solution: |
  cd ~/lab/design/task-drop
  cat > count.ts <<'EOF'
  function count(x: { length: number }): number {
    return x.length
  }

  console.log(count("hello"))
  EOF
  tsc --noEmit count.ts
  tsx count.ts
```

```task
id: oa-keep-generic
title: Keep the generic that relates input to output
goal: |
  Work in `~/lab/design/task-keep`. Write `last.ts` with a function, `last`, that returns the final element of an array. Type it so that passing a `number[]` gives `number | undefined` and passing a `string[]` gives `string | undefined`, with the signature `function last<T>(xs: T[]): T | undefined`. Its type parameter appears in both the parameter and the return. Then log `last([10, 20, 30])`. After that, store the same call in a `number | undefined`, and call `.toFixed(0)` on it, to prove that the type flowed through.

  One check confirms the signature of `last`, and prints `ok`. One runs `tsc --noEmit last.ts`, finds no errors, and prints `clean`. The last runs `tsx last.ts`, and must print exactly:

  ```
  30
  30
  ```
setup: |
  mkdir -p /home/learner/lab/design/task-keep
hints:
  - '`T` appears in the parameter and in the return, so it earns its place.'
  - 'Return `xs[xs.length - 1]`.'
  - 'To prove that the type flowed, assign the result to a `number | undefined`, check that it is not `undefined` and call `.toFixed(0)`. If the return were `unknown`, this would not compile.'
checks:
  - name: The generic links parameter to return
    run: 'cd /home/learner/lab/design/task-keep && grep -qE "last\s*<\s*T\s*>\s*\(\s*xs\s*:\s*T\[\]\s*\)\s*:\s*T\s*\|\s*undefined" last.ts && echo ok'
    expect: ok
  - name: The number type flows through with no unknown error
    run: 'cd /home/learner/lab/design/task-keep && tsc --noEmit last.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
  - name: It returns the last element
    run: 'cd /home/learner/lab/design/task-keep && tsx last.ts'
    expect: |
      30
      30
solution: |
  cd ~/lab/design/task-keep
  cat > last.ts <<'EOF'
  function last<T>(xs: T[]): T | undefined {
    return xs[xs.length - 1]
  }

  console.log(last([10, 20, 30]))

  const n: number | undefined = last([10, 20, 30])
  if (n !== undefined) {
    console.log(n.toFixed(0))
  }
  EOF
  tsc --noEmit last.ts
  tsx last.ts
```
