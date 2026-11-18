---
id: keeping-it-maintainable
title: "Keeping it maintainable"
summary: "Once you can compute types, it is tempting to compute everything, and a codebase can fill with clever types that nobody else can read, that compile slowly and that produce error messages a page long. This closing lesson is about restraint. It measures the compile-time cost of type-level arithmetic with `--extendedDiagnostics`, shows a computed type leaking into an unreadable error when a value does not match and recalls the `TS2589` ceiling. Then it gives the decision rule. Write a type-level program only when a simpler type or a runtime check cannot express the constraint, which is rarer than it feels."
minutes: 25
objectives:
  - "Measure the compile-time cost of a type-level program with `--extendedDiagnostics`"
  - "See a computed type leak into an unreadable error message"
  - "Recall the hard limits, the `TS2589` depth cap and errors that do not point at the cause"
  - "Prefer a plain type or a runtime check unless neither can express the constraint"
  - "Recognize when type-level cleverness costs the team more than it saves"
sources:
  - title: "TypeScript Wiki: Performance (Writing Easy-to-Compile Code)"
    url: https://github.com/microsoft/TypeScript/wiki/Performance#writing-easy-to-compile-code
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
resources:
  - title: "TypeScript Wiki: Performance"
    url: https://github.com/microsoft/TypeScript/wiki/Performance
    kind: reference
    note: "The maintainers' guidance on keeping type checking fast. Its Naming Complex Types section explains that a conditional type written inline is evaluated again at every call, and its extendedDiagnostics section shows the report that this lesson reads."
  - title: "TypeScript Handbook: Creating Types from Types"
    url: https://www.typescriptlang.org/docs/handbook/2/types-from-types.html
    kind: docs
    note: "The overview of the type operators that this part of the course built on. Keeping them maintainable means knowing when a plain union or interface is the better tool."
---

## The temptation, and the thesis

By now you can make the type system branch, loop, parse, count and enforce a state machine. The danger is that it is fun, and fun is a poor guide to engineering. A type-level program that you wrote in an afternoon is a program that the next person has to read, debug and compile every time they build. This lesson balances the last five, because the skill that matters most is knowing when not to use this.

Three costs are concrete and measurable. Type-level programs are slow to compile, they produce terrible error messages when something does not line up, and they hit hard limits. Take them one at a time, with real numbers.

## The compile-time cost

Every type-level computation is work that the compiler does on every build. `--extendedDiagnostics` reports that work, and the number to watch is *instantiations*, the count of times that the compiler expanded a generic type. This file has four small type-level additions:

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

The report has many lines, and the `...` lines stand for the ones left out here. The `Instantiations` line says 124,118 for four sums that a person can compute in their head. With ordinary runtime addition in place of the type-level arithmetic, the same count drops:

```console
$ cat light.ts
const x = 100 + 100 + 150 + 250
console.log(x)

$ tsc --noEmit --extendedDiagnostics light.ts
...
Instantiations:  34231
...
```

That is 34,231 instantiations, and nearly all of them come from checking the standard library declarations, not your code. The four additions cost about ninety thousand instantiations on their own. In a file this size, nobody notices. Across a real codebase, where clever types are imported and instantiated again in hundreds of places, this is how a project ends up with a type check that takes thirty seconds and an editor that lags on every keystroke. The cost stays invisible until it is large.

```quiz
id: kim-cost
question: "In `tsc --extendedDiagnostics` output, what does a high `Instantiations` count indicate?"
options:
  - text: "The compiler expanded generic types many times, because heavy type-level work drives the count up, and that work slows every build and the editor"
    correct: true
  - "The program allocates many objects at runtime, because each instantiation creates an object"
  - "The code has many `any` types, because each `any` is instantiated separately"
  - "The output bundle will be large, because each instantiation is emitted as code"
explain: "`Instantiations` counts how many times the checker instantiated a generic type. Type-level programs such as recursive counters and deep conditionals drive this number up, and because the work repeats on every type check, it is a direct, measurable cost to compile speed and editor response."
```

## The error-message cost

When a value does not match a computed type, the compiler does not say "you wanted `BuildTuple<12>`." It has already expanded the type, so it shows you the expansion. A three-element array checked against a computed twelve-element tuple produces this:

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

The position `(4,7)` points at `t`. The expected type is spelled out as twelve `unknown`s, and the second line says that the source has 3 elements where the target requires 12. At `BuildTuple<12>` the message is only verbose. At `BuildTuple<200>`, the compiler cuts the type off after about 400 characters and ends it with `...`, so the message does not even show the whole expected type. Either way, the name of the type function that produced it, the one word that would help, is gone. The type-test helpers from the testing-types lesson fail the opposite way. `Expect<Equal<...>>` reduces every mismatch to the same message, `Type 'false' does not satisfy the constraint 'true'`, which tells you that a test failed but never which value was wrong. A computed type is much harder to debug than a hand-written one.

## The hard ceiling

Type-level recursion stops at the `TS2589` cap, at a tuple length of 1000 for the tail-recursive counter from [[recursive-and-variadic-types]], and after about 50 levels for a counter that is not tail-recursive. No compiler option raises it. A type-level program that needs to go deeper than the compiler allows is not slow or ugly, because it does not work at all, and you find out only when someone gives it a larger input. Designing around a ceiling that you cannot move is a permanent cost of the approach.

## The decision rule

Put the three costs together and the rule follows. Write a type-level program only when a plain type or a runtime check cannot express the constraint, and make sure that it cannot before you start. Most of the time, something simpler wins:

- A fixed set of cases is a union, not a computed type. `type Status = "idle" | "active" | "done"` beats any clever derivation.
- A lookup is an object type with an indexed access, not a ladder of conditionals. `Config["mode"]` is clear, and a nested `extends` chain is not.
- A value that you need at runtime is a runtime computation with a narrow type. If you want the sum `a + b`, write `a + b`. Type-level arithmetic earns its place only when the type of a later value must depend on the count, as with a fixed-length tuple, a parsed route or a builder that tracks what you have set.
- A complex invariant is often best checked at runtime by validation that narrows to a simple type, which [[runtime-validation]] covers, and not by a type that tries to prove the invariant from its structure.

The real uses are narrow. They sit at a library boundary, where the types are the public API and a precise computed type saves every caller from mistakes, such as a typed route table, a query builder or a form schema. There the author pays the cost once, and every caller gets the benefit. Inside ordinary application code, a clever type usually costs more than the rigor it seems to add. Write the plain type, and keep the cleverness for the boundary that needs it.

```quiz
id: kim-rule
question: "You need a value's type to be one of three fixed states. What is the maintainable choice?"
options:
  - text: "A plain union `\"idle\" | \"active\" | \"done\"`, because a fixed set of cases needs no type-level computation"
    correct: true
  - "A recursive conditional type that derives the states, because a derived set cannot drift"
  - "A mapped type over a tuple of states, because it keeps the states in order"
  - "A template literal type that generates them, because it avoids repeating the strings"
explain: "A fixed set of cases is what a union is for. Conditional, mapped or template machinery here adds compile cost and makes the code harder to read, with no benefit. Type-level programming is for constraints that a plain type cannot express, not for ones that it expresses well."
```

```mistakes
- **Computing at the type level what you need at runtime.** If the program must produce the sum, write `a + b`. Type-level arithmetic is justified only when the type of a later value depends on the count, not when you want the number.
- **Replacing a readable union with a derived type.** A union of literals is the clearest thing in the language. A conditional type that generates the same members is slower to compile, harder to read and no safer.
- **Ignoring compile time until the editor lags.** Instantiation cost is invisible in one file and large across a codebase. Run `--extendedDiagnostics` when a type feels heavy, and treat a type that drives the count up sharply as a warning sign.
- **Shipping a clever type with no type tests.** If you do write a type-level program at a boundary, test it with the `Equal` and `Expect` helpers from the testing-types lesson. A computed type without tests is the one most likely to decay into `any` and take the whole API with it.
```

## Practice

```task
id: kim-prefer-union
title: Replace a derived type with a plain union
goal: |
  Work in `~/lab/type-level-programming`. Suppose that some code derives a set of states with type-level machinery. Write `plain.ts` with the plain union `type Status = "idle" | "active" | "done"` instead, and a function `function label(s: Status): string` that returns the state it receives. Print `label("active")`. A call with a value outside the union, such as `label("paused")`, must not type-check, and the union enforces that with no computed type.

  `plain.ts` must type-check under `strict`. The check looks for `"idle" | "active" | "done"`, and the output of `node plain.ts` must be exactly:

  ```
  active
  ```
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'A fixed set of cases is a union of string literals.'
  - 'Annotate the parameter as `s: Status`, and the union does the checking.'
  - 'Print `label("active")`.'
checks:
  - name: The file type-checks under strict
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
  Work in `~/lab/type-level-programming`. Write `wall.ts` with the tail-recursive `BuildTuple`, `type TooBig = BuildTuple<1000>["length"]` and `const b: TooBig = 1000`. The compiler refuses it, which shows that type-level recursion has a ceiling that you cannot move.

  The check runs `tsc --noEmit wall.ts`, and its output must mention `TS2589`, the error for an instantiation that is too deep.
setup: |
  mkdir -p /home/learner/lab/type-level-programming
hints:
  - 'Use the same tail-recursive `BuildTuple` as the type-level-arithmetic lesson.'
  - 'A length of 1000 goes past the depth cap.'
  - 'The check searches the `tsc` output for `error TS2589`.'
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
