---
id: keeping-it-maintainable
title: "Keeping it maintainable"
summary: "Type-level programming is seductive: once you can compute types, it is tempting to compute everything, and a codebase can fill with clever types that nobody else can read, that compile slowly, and that produce error messages a page long. This closing lesson is about restraint. It measures the real compile-time cost of type-level arithmetic with `--extendedDiagnostics`, shows how a computed type leaks into an unreadable error when a value does not match, recalls the hard `TS2589` ceiling, and gives you the decision rule: reach for a type-level program only when a simpler type or a runtime check genuinely cannot express the constraint — which is rarer than it feels."
minutes: 25
objectives:
  - "Measure the compile-time cost of a type-level program with `--extendedDiagnostics`"
  - "See a computed type leak into an unreadable error message"
  - "Recall the hard limits: the `TS2589` depth cap and poor error locality"
  - "Apply the rule: prefer a plain type or a runtime check unless neither can express it"
  - "Recognise when type-level cleverness costs the team more than it saves"
sources:
  - title: "TypeScript Performance: Writing Easy-to-Compile Code"
    url: https://github.com/microsoft/TypeScript/wiki/Performance#writing-easy-to-compile-code
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
resources:
  - title: "TypeScript Wiki: Performance"
    url: https://github.com/microsoft/TypeScript/wiki/Performance
    kind: reference
    note: "The maintainers' own guidance on keeping type-checking fast, including why deep recursive and heavily-generic types slow the compiler. The measurements in this lesson are the local version of that advice."
  - title: "TypeScript Handbook: Creating Types from Types"
    url: https://www.typescriptlang.org/docs/handbook/2/types-from-types.html
    kind: docs
    note: "The overview of the operators this whole part built on. Keeping them maintainable means knowing when a plain union or interface from this chapter is the better tool."
---

## The temptation, and the thesis

By now you can make the type system compute: branch, loop, parse, count, enforce a state machine. The danger is that it is *fun*, and fun is a poor guide to engineering. A type-level program you wrote in an afternoon is a program the next person has to read, debug, and compile every single time they build. This lesson is the counterweight to the last five: the skill that matters most is knowing when **not** to reach for this.

Three costs are concrete and measurable. Type-level programs are slow to compile, they produce terrible error messages when something does not line up, and they hit hard limits. Take them one at a time, with real numbers.

## The compile-time cost

Every type-level computation is work the compiler does on every build. `--extendedDiagnostics` reports that work; the number to watch is **instantiations**, the count of times the compiler expanded a generic type. Here is a file with four small type-level additions:

```console
$ cat heavy.ts
type BuildTuple<N extends number, Acc extends unknown[] = []> =
  Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>
type Add<A extends number, B extends number> =
  [...BuildTuple<A>, ...BuildTuple<B>]["length"]

type S1 = Add<100, 100>
type S2 = Add<200, 150>
type S3 = Add<300, 200>
type S4 = Add<400, 250>
const x: S4 = 650
console.log(x)

$ tsc --noEmit --extendedDiagnostics heavy.ts
...
Instantiations:  124118
...
```

124,118 instantiations — the count of times the compiler expanded a generic type — for four sums a person computes in their head. Replace the type-level arithmetic with ordinary runtime addition and the same diagnostic collapses:

```console
$ cat light.ts
const x = 100 + 100 + 150 + 250
console.log(x)

$ tsc --noEmit --extendedDiagnostics light.ts
...
Instantiations:  34231
...
```

34,231 instantiations — and nearly all of that is the standard library loading, not your code. The four additions added roughly ninety thousand instantiations on their own. On a file this size nobody notices; multiplied across a real codebase, where clever types get imported and re-instantiated in hundreds of places, this is how a project arrives at a thirty-second type-check and an IDE that lags on every keystroke. The cost is invisible until it is not.

```quiz
id: kim-cost
question: "In `tsc --extendedDiagnostics` output, what does a high `Instantiations` count indicate?"
options:
  - text: "The compiler expanded generic types many times — heavy type-level work that slows every build and the editor"
    correct: true
  - "The program allocates many objects at runtime"
  - "There are many `any` types in the code"
  - "The output bundle will be large"
explain: "`Instantiations` counts how many times the checker instantiated a generic type. Type-level programs — recursive counters, deep conditionals — drive this number up, and because the work repeats on every type-check, it is a direct, measurable cost to compile speed and editor responsiveness."
```

## The error-message cost

When a value does not match a computed type, the compiler cannot say "you wanted `Add<2, 3>`"; it has already expanded the type, so it shows you the expansion. A three-element array against a computed twelve-element tuple produces this:

```console runnable
$ mkdir -p ~/lab/type-level-programming

$ cd ~/lab/type-level-programming

$ cat > ugly.ts <<'EOF'
type BuildTuple<N extends number, Acc extends unknown[] = []> =
  Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>

const t: BuildTuple<12> = [1, 2, 3]
EOF

$ tsc --noEmit ugly.ts
ugly.ts(4,7): error TS2322: Type '[number, number, number]' is not assignable to type '[unknown, unknown, unknown, unknown, unknown, unknown, unknown, unknown, unknown, unknown, unknown, unknown]'.
  Source has 3 element(s) but target requires 12.
```

The expected type is spelled out as twelve `unknown`s. At `BuildTuple<12>` it is merely verbose; at `BuildTuple<200>`, or a deeply nested conditional, the error is a wall of text that scrolls off the screen, and the one word that would help — the name of the type function that produced it — is gone. The type-test helpers from the last lesson have the opposite failure: `Expect<Equal<...>>` collapses *every* mismatch to the same five words, `Type 'false' does not satisfy the constraint 'true'`, telling you a test failed but never which value was wrong. Either way, a computed type is far harder to debug than a hand-written one.

## The hard ceiling

Finally, the wall. Type-level recursion stops at the `TS2589` cap — around a tuple length of 1000 for the tail-recursive counter of [[recursive-and-variadic-types]], and far sooner for anything that recurses per unit rather than per operand. There is no raising it. A type-level program that needs to go deeper than the compiler allows is not slow or ugly; it simply does not work, and you discover that only when someone feeds it a larger input. Designing around a ceiling you cannot move is a permanent tax on the approach.

## The decision rule

Put the three costs together and the rule writes itself. **Reach for a type-level program only when a plain type or a runtime check cannot express the constraint — and check that it truly cannot before you do.** Most of the time something simpler wins:

- A fixed set of cases is a **union**, not a computed type. `type Status = "idle" | "active" | "done"` beats any clever derivation.
- A lookup is an **object type** with an indexed access, not a conditional ladder. `Config["mode"]` is clear; a nested `extends` chain is not.
- A value you need at runtime is a **runtime computation** with a narrow type. If you want the sum `a + b`, write `a + b`; type-level arithmetic earns its place only when the *type* of a later value must depend on the count — a fixed-length tuple, a parsed route, a builder that tracks what you have set.
- A complex invariant is often best as a **runtime validation** (the subject of [[runtime-validation]]) that narrows to a simple type, not a type that tries to prove the invariant structurally.

The genuine uses are real but narrow: a library boundary where the types are the public API and a precise computed type saves every caller from mistakes — a typed route table, a query builder, a form schema. There, the cost is paid once by the author and the benefit is collected by everyone. Inside ordinary application code, a clever type is usually a liability wearing the costume of rigor. Write the boring type; keep the cleverness for the boundary that earns it.

```quiz
id: kim-rule
question: "You need a value's type to be one of three fixed states. What is the maintainable choice?"
options:
  - text: "A plain union `\"idle\" | \"active\" | \"done\"` — no type-level computation is needed"
    correct: true
  - "A recursive conditional type that derives the states"
  - "A mapped type over a tuple of states"
  - "A template literal type that generates them"
explain: "A fixed set of cases is exactly what a union is for. Reaching for conditional, mapped, or template machinery here adds compile cost and reading difficulty with no benefit. Type-level programming is for constraints a plain type cannot express — not for ones it expresses perfectly well."
```

```mistakes
- **Computing at the type level what you need at runtime.** If the program must produce the sum, write `a + b`. Type-level arithmetic is justified only when a later value's *type* depends on the count, not when you just want the number.
- **Replacing a readable union with a derived type.** A union of literals is the clearest thing in the language. A conditional type that generates the same members is slower to compile, harder to read, and no safer.
- **Ignoring compile time until the editor lags.** Instantiation cost is invisible per-file and brutal in aggregate. Run `--extendedDiagnostics` when a type feels heavy, and treat a type that drives the count up sharply as a smell.
- **Shipping a clever type with no type tests.** If you do write a genuine type-level program at a boundary, test it with the `Equal`/`Expect` helpers from this module's testing lesson — an undertested computed type is the one most likely to rot into `any` and take the whole API down with it.
```

## Practice

```task
id: kim-prefer-union
title: Replace a derived type with a plain union
goal: |
  Work in `~/lab/type-level-programming`. Suppose some code computes a set of states with machinery. Write `plain.ts` that instead declares `type Status = "idle" | "active" | "done"` directly, a function `function label(s: Status): string` returning the state back, and prints `label("active")`:

  ```
  active
  ```

  Passing a non-state like `label("paused")` must not type-check — the union already enforces the set, with no computed type.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'A fixed set of cases is a union of string literals.'
  - 'Annotate the parameter `s: Status`; the union does the checking.'
  - 'Print `label("active")`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/type-level-programming && tsc --noEmit --strict plain.ts && echo clean
    expect: clean
  - name: It uses a plain union, not a conditional or mapped type
    run: cd /home/learner/lab/type-level-programming && grep -q '"idle" | "active" | "done"' plain.ts && echo ok
    expect: ok
  - name: It prints the state
    run: cd /home/learner/lab/type-level-programming && node plain.ts
    expect: active
solution: |
  cd ~/lab/type-level-programming
  cat > plain.ts <<'EOF'
  type Status = "idle" | "active" | "done"

  function label(s: Status): string {
    return s
  }

  console.log(label("active"))
  EOF
  tsc --noEmit --strict plain.ts
  node plain.ts
```

```task
id: kim-see-the-wall
title: Observe the TS2589 ceiling
goal: |
  Still in `~/lab/type-level-programming`, write `wall.ts` with the tail-recursive `BuildTuple`, then `type TooBig = BuildTuple<1000>["length"]` and `const b: TooBig = 1000`. Confirm the compiler refuses it with `TS2589` — proof that type-level recursion has a hard ceiling you cannot move.

  Run `tsc --noEmit wall.ts` and confirm it reports `TS2589: Type instantiation is excessively deep and possibly infinite`.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'Use the same tail-recursive `BuildTuple` as the arithmetic lesson.'
  - 'A length of 1000 crosses the depth cap.'
  - 'The check greps the error output for the TS2589 code.'
checks:
  - name: The deep instantiation is rejected with TS2589
    run: cd /home/learner/lab/type-level-programming && tsc --noEmit wall.ts 2>&1 | grep -q 'error TS2589' && echo ok
    expect: ok
solution: |
  cd ~/lab/type-level-programming
  cat > wall.ts <<'EOF'
  type BuildTuple<N extends number, Acc extends unknown[] = []> =
    Acc["length"] extends N ? Acc : BuildTuple<N, [...Acc, unknown]>

  type TooBig = BuildTuple<1000>["length"]
  const b: TooBig = 1000
  EOF
  tsc --noEmit wall.ts
```
