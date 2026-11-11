---
id: avoiding-over-abstraction
title: "Avoiding over-abstraction"
summary: "Abstraction is not free — every generic parameter, interface and indirection is something a reader has to hold in their head and a future change has to route around — so the rule is to keep it proportional to the problem. This lesson puts the test to work: a type parameter earns its place only when it appears at least twice and ties input to output, so `firstOf<T>` is worth it while a `logLength<T>` whose `T` appears once is pure ceremony, and over-generalising all the way to `unknown` costs you just as much. Each verdict is shown against a real `tsc`."
minutes: 23
objectives:
  - "Name the cost of an abstraction: indirection, a wider type signature, and harder change"
  - "Apply the rule that a type parameter should appear at least twice to be worth adding"
  - "Keep a generic when it links input to output, and drop it when it links nothing"
  - "Recognise premature generality — a `Container<T>` or extra layer with one real use"
  - "Wait for the third concrete case before extracting a shared abstraction"
sources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
  - title: "TypeScript Do's and Don'ts: use types where possible"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
resources:
  - title: "TypeScript Handbook: Generic guidelines — type parameters should appear twice"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#guidelines-for-writing-good-generic-functions
    kind: reference
    note: "The handbook's own rule, with the reasoning: if a type parameter only appears in one place, it is not relating anything and should be removed."
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
    kind: reference
    note: "The `extends` constraints you reach for when a generic genuinely is warranted, so the parameter carries the bound it needs instead of widening to `unknown`."
---

## Abstraction has a price

It is tempting to read "composition," "dependency injection" and "generics" as a license to abstract everything, and this module ends by pushing the other way. Every abstraction you add has a cost paid by every future reader and every future change: a generic parameter is one more variable to track through a signature, an interface is one more indirection between the call and the code that runs, a layer is one more hop to trace when something breaks. When the abstraction is buying you real flexibility or safety, that cost is worth it. When it is not, you have made the code harder to read and harder to change *in exchange for nothing* — which is the exact opposite of what abstraction is supposed to do.

The hard part is telling the two apart, because premature abstraction feels like good engineering while you are doing it. Generics are where it shows up most, and there is a sharp, checkable rule for them.

## A type parameter should appear at least twice

The handbook's own guideline: a type parameter exists to *relate* things — to say "the type that comes in is the type that goes out," or "these two arguments are the same type." If a type parameter appears in only one place, it relates nothing, and it is pure ceremony. Here is one that appears once:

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

```console
$ tsc --noEmit once.ts
```

It compiles, and it works. But look at `T`: it appears only in the parameter `x: T`, nowhere in the return, nowhere else. The `<T extends { length: number }>` is doing a job that `{ length: number }` alone would do — the generic adds a name and a bound that relate to nothing. Strip it out and the function is identical in behaviour and simpler to read:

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

Same calls, same output — `"hello"` has length `5`, `[1, 2, 3]` has length `3` — and no type parameter to parse. The generic version was abstraction with no payoff: you pay the reading cost of `<T extends ...>` and get nothing a plain parameter type would not give. The rule caught it: `T` appeared once, so it had to go.

```quiz
id: oa-twice
question: "By the \"appears at least twice\" rule, why is `<T>` needless in `function logLength<T extends { length: number }>(x: T): void`?"
options:
  - text: "`T` appears only in the parameter and nowhere else, so it relates nothing — a plain `x: { length: number }` is identical and simpler"
    correct: true
  - "`T` is unconstrained, so it defaults to `any`"
  - "Generics are not allowed to have constraints"
  - "`void` return types cannot be generic"
explain: "A type parameter is worth adding when it ties two positions together — an argument to the return, or one argument to another. Here `T` shows up only in `x: T`, relating nothing, so it is ceremony. Replacing it with the constraint type directly gives the same function with less to read."
```

## Keep the generic when it links input to output

The rule cuts both ways: when a type parameter *does* appear twice and ties things together, it is earning its place and you should keep it. `firstOf` returns an element of the array it was given, so the element type links the input to the output:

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

Here `T` appears in the parameter (`T[]`) *and* the return (`T | undefined`). That is the generic doing real work: pass an array of numbers and you get a `number | undefined`; pass an array of strings and you get `string | undefined`. The type flows through. Try to avoid the generic by widening to `unknown` and you lose exactly that link:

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

Now `firstOf` forgets what it was given — the return is `unknown`, and `n.toFixed(2)` is **TS18046** because you cannot call a number method on `unknown` without re-checking. Over-generalising is its own kind of over-abstraction: `unknown` "works for everything" by being useless to the caller. The generic was the *right* amount of abstraction — not too much, not too little — because it carried precisely the relationship the function actually has. `[[generics]]` and `[[generic-constraints-and-defaults]]` cover writing them well.

## Premature generality

The same instinct misfires beyond generic functions. A `Repository<T>` interface when the app stores exactly one kind of entity, a `Container<T>` wrapper around values that are only ever used directly, a plugin system with one plugin, an abstract base class with one subclass — each adds a slot for variation that does not exist yet. The tell is a generic parameter or an interface with a single real implementation and no second one on the horizon. You built the joint before there was anything to bend.

The reliable antidote is the **rule of three**: write the concrete thing the first time, write it again — duplicated — the second time, and only on the *third* real occurrence extract the abstraction, now that you can see what actually varies between the three. Two cases is not enough signal; the shared shape you guess from two is usually wrong, and an abstraction fitted to the wrong axis is harder to remove than the duplication it replaced. Waiting costs you a little copy-paste; abstracting early costs you a wrong abstraction that every future case has to be bent to fit. `[[type-level-programming]]` is powerful, and the same restraint applies there most of all — reach for it when the problem genuinely is at the type level, not because it is impressive.

## Proportion is the whole point

None of this argues against abstraction — the rest of the module argued *for* it. The point is proportion. Composition, injection and generics are tools for managing real variation and real dependencies; used on variation that exists, they make change safe. Used on variation you imagined, they make change expensive and reading slow. Before you add a type parameter, an interface or a layer, ask what concrete problem it solves *today*. If you can answer, keep it. If the answer is "it might be useful later," that is the sound of over-abstraction, and the cheaper move is to wait until later actually arrives.

## Mistakes

```mistakes
- **Adding a type parameter that appears once.** It relates nothing and only widens the signature. Replace it with the constraint type used directly; the function is identical and simpler.
- **Widening to `unknown` or `any` to dodge a generic.** That throws away the input-to-output link a generic would carry, pushing the lost type information onto every caller as a re-check. If the types are related, a generic is the right tool, not `unknown`.
- **Building a `Container<T>` / `Repository<T>` with one real use.** A generic slot with a single implementation and no second one coming is variation you imagined. Write the concrete type; generalise when a real second case appears.
- **Abstracting on the second occurrence.** Two cases rarely reveal the true axis of variation, so the shared abstraction you extract is usually fitted to the wrong one. Wait for the third real case before extracting.
- **Adding a layer for flexibility nobody asked for.** An extra interface or indirection "in case we swap it later" is a cost paid now for a benefit that may never come. Add the seam when the swap is real, not on speculation.
```

## Practice

```task
id: oa-drop-generic
title: Remove a type parameter that appears once
goal: |
  Work in `~/lab/design/task-drop`. You are given a needlessly generic function. Rewrite it WITHOUT the type parameter, keeping the same behaviour. Put in `count.ts` a function `count(x: { length: number }): number` that returns `x.length` — no generics. Call it with `"hello"` and log the result.

  `count.ts` must have no `<` type-parameter syntax on the function, must type-check clean, and `tsx count.ts` must print `5`.
setup: |
  mkdir -p /home/learner/lab/design/task-drop
hints:
  - 'The original was `function count<T extends { length: number }>(x: T): number`. The `T` appears only in `x: T`, so it is removable.'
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
title: Keep the generic that actually relates input to output
goal: |
  Work in `~/lab/design/task-keep`. Write `last.ts` with a function `last` that returns the final element of an array, typed so that passing a `number[]` yields `number | undefined` and passing a `string[]` yields `string | undefined`. This requires a type parameter that appears in both the parameter and the return. Then log `last([10, 20, 30])` and, on the next line, call `.toFixed(0)` on a `number`-typed result to prove the type flowed through.

  `last.ts` must type-check clean, and `tsx last.ts` must print `30` then `30`.
setup: |
  mkdir -p /home/learner/lab/design/task-keep
hints:
  - 'The signature is `function last<T>(xs: T[]): T | undefined` — `T` appears in the parameter AND the return, so it is earning its place.'
  - 'Return `xs[xs.length - 1]`.'
  - 'To prove the type flowed, assign to a `number | undefined`, guard it, and call `.toFixed(0)` — if the return were `unknown`, this would not compile.'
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
