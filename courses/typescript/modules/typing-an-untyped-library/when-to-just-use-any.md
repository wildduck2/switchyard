---
id: when-to-just-use-any
title: "When to just use any"
summary: "A one-line `declare module \"pkg\";` with no body silences `TS7016` by typing the whole module as `any`. With it go every typo check, every wrong-argument error and all autocomplete. This lesson watches nonsense compile under a blanket declaration, and then watches a five-line precise declaration catch the same typo as `TS2551`. `any` should be a deliberate, commented, local decision for a boundary you validate or a corner you rarely touch. It should not be a reflex, and it is almost never better than typing the few members that you use."
minutes: 24
objectives:
  - "Silence `TS7016` with a blanket `declare module \"pkg\";` and know that it types the module as `any`"
  - "See that `any` compiles typos and wrong types that a precise declaration rejects"
  - "Prefer a minimal precise declaration of the members you use over a blanket `any`"
  - "Name the cases where `any` is a reasonable deliberate choice"
  - "Prefer `unknown` plus validation at a data boundary over `any`"
sources:
  - title: "TypeScript Handbook: Everyday Types, any"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
  - title: "TypeScript 2.0 Release Notes: Shorthand Ambient Module Declarations"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-0.html#shorthand-ambient-module-declarations
  - title: "TSConfig Reference: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
resources:
  - title: "TSConfig Reference: strict"
    url: https://www.typescriptlang.org/tsconfig/#strict
    kind: reference
    note: "`strict` turns on `noImplicitAny`, which makes an untyped import an error instead of a silent `any`. A blanket declaration takes a single module back out of that check on purpose."
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The alternative to `any` at a data boundary. Take the value as `unknown` and narrow it with real checks, so the untyped edge stays contained instead of spreading."
---

## The blanket declaration

Every fix for an untyped dependency so far has described the shape of the library. There is also a way to describe nothing. A *shorthand ambient module*, `declare module "pkg";` with no body, silences `TS7016` by typing the entire module as `any`.

```console runnable
$ mkdir -p ~/lab/typing-an-untyped-library/just-any

$ cd ~/lab/typing-an-untyped-library/just-any

$ cat > blanket.d.ts <<'EOF'
declare module "wildchart";
EOF

$ cat > loose.ts <<'EOF'
import chart from "wildchart"

chart.renderr(1, 2, 3)
const x: number = chart.render()
console.log(x)
EOF

$ tsc --noEmit loose.ts blanket.d.ts

$ echo "exit $?"
exit 0
```

It compiles with exit status 0, and look at what it let through. `chart.renderr(1, 2, 3)` calls a method that does not exist, with three arguments. `const x: number = chart.render()` assigns the result to a `number` with no idea whether `render` returns one. The compiler accepts both, because `chart` is `any`. Every property of an `any` value is `any`, and `any` is assignable to every type. The blanket declaration did not type the module. It turned type-checking off for it.

This `any` is explicit, which is why `noImplicitAny` allows it, since you asked for it. The implicit `any` that `TS7016` refuses is the one that you did not ask for. The effect at every call site is the same, though, and nothing is checked.

```quiz
id: wja-blanket
question: "You add `declare module \"wildchart\";` with no body, and the `TS7016` goes away. What did it do to the type of the module?"
options:
  - text: "It typed the whole module as `any`, so every use of it is unchecked"
    correct: true
  - "It inferred the real shape of the module, because the compiler read its JavaScript"
  - "It typed the module as `unknown`, so you must narrow it before each use"
  - "It suppressed only the `TS7016` error, because the import still has no type"
explain: "A shorthand ambient module, `declare module \"name\";`, types the module as `any`. The error disappears because you accepted `any` explicitly, but every property access and call on the import is now unchecked."
```

## What the checking was buying

To see the cost, describe the module properly, with only the one method that you use, and make the same typo:

```console runnable
$ cat > precise.d.ts <<'EOF'
declare module "wildchart" {
  const chart: {
    render(): string
  }
  export default chart
}
EOF

$ cat > typo.ts <<'EOF'
import chart from "wildchart"

console.log(chart.renderr())
EOF

$ tsc --noEmit typo.ts precise.d.ts
typo.ts(3,19): error TS2551: Property 'renderr' does not exist on type '{ render(): string; }'. Did you mean 'render'?
```

`TS2551` points at `renderr` on line 3, column 19, and suggests the fix, `Did you mean 'render'?`. The precise declaration is only five lines, yet it catches the typo at compile time, drives autocomplete and documents the one method that you call. Under the blanket `any`, the same typo compiles and fails only at runtime, with `TypeError: chart.renderr is not a function`. That is the trade. A few lines of declaration keep mistakes at compile time, and without them every mistake moves to runtime.

```quiz
id: wja-precise-wins
question: "A library ships no types and you call three of its functions. What is usually the best move?"
options:
  - text: "Write a small declaration for only those three functions, because it gives most of the safety for little effort"
    correct: true
  - "Write a blanket `declare module \"lib\";`, because `any` is the quickest way to compile"
  - "Cast every call to `any` at the call site, because that keeps the `any` local"
  - "Avoid the library until someone publishes `@types` for it, because a hand-written declaration is never safe"
explain: "You need types only for the part of the API that you touch. A small precise declaration of those members gives you checking and autocomplete there for a few lines, and it beats a blanket `any` in nearly every case."
```

## When `any` is the right call

`any` is a tool, but a deliberate and local one. A blanket declaration or a targeted `any` is reasonable in these cases:

- **A large library used at one or two call sites.** Typing a sprawling API in full to call it twice is hours of work for almost no return. Type those two calls precisely if you can, and leave the rest as `any`.
- **A boundary that you validate anyway.** If the value comes in untyped and you validate it at once, for example by parsing a response or checking a schema, the `any` stays at the edge, and everything past the check is typed. It is better still to take the value as `unknown` and narrow it, which [[runtime-validation]] covers.
- **The middle of a migration.** When you move a JavaScript codebase to TypeScript, a blanket declaration unblocks the build now, so that you can tighten the types module by module later. [[migrating-js-to-ts]] covers that workflow.
- **A dynamic API** whose shape precise types cannot express. This is rare, but it happens.

What makes these cases acceptable is that the decision is scoped and visible. It covers one module or one call site and has a comment that says why. It is not a reflex for the moment an error appears. An `any` that leaks, for example by being returned from a function or stored in a shared structure, stops being local and turns off checking far from where you wrote it.

When the untyped value is data instead of an API, such as a parsed payload or user input, use `unknown` instead of `any`. `unknown` also accepts anything, but it forces a check before use, so the untyped edge stays contained. `any` gives up on checking, and `unknown` waits until you can check the value safely.

```mistakes
- **Reaching for a blanket `declare module` as soon as you see `TS7016`.** It is the fix with the widest reach. Try the `@types` install and a small precise declaration first, and keep a blanket `any` as the last resort.
- **Letting an `any` escape its boundary.** Returning `any` from a function or storing it in shared state spreads unchecked types through code that never chose them. Narrow it or assert a real type before it leaves the edge.
- **Using `any` for untyped data instead of `unknown`.** `any` lets a bad value flow everywhere, and `unknown` forces a check first. For parsed or external data, `unknown` with narrowing is the safer default.
- **Leaving a deliberate `any` without a comment.** Six months later, nobody can tell a considered `any` from a lazy one. A one-line note on why checking is off keeps it a decision and not a leak.
```

## Practice

```task
id: wja-blanket-compiles
title: Watch a blanket any compile nonsense
goal: |
  Work in `~/lab/typing-an-untyped-library/just-any`. Write two files:

  - `shim.d.ts`, with the blanket declaration `declare module "mystery";`.
  - `misuse.ts`, which imports `thing` from `"mystery"` and calls a made-up method with made-up arguments, such as `thing.doesNotExist("a", "b")`.

  One check runs `tsc --noEmit misuse.ts shim.d.ts`, which must report no errors despite the nonsense, because the module is `any`. Another confirms that `shim.d.ts` has a line that ends in `declare module "mystery";`.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/just-any
hints:
  - 'The blanket declaration is exactly `declare module "mystery";` with no body.'
  - 'Call any method name you like on the import, because `any` accepts all of them.'
  - 'A clean compile prints nothing, so run `echo "exit $?"` after it to see the status.'
checks:
  - name: The blanket-any module compiles the nonsense
    run: cd /home/learner/lab/typing-an-untyped-library/just-any && tsc --noEmit misuse.ts shim.d.ts && echo clean
    expect: clean
  - name: The declaration is a shorthand ambient module
    run: cd /home/learner/lab/typing-an-untyped-library/just-any && grep -Eq 'declare module "mystery";[[:space:]]*$' shim.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typing-an-untyped-library/just-any
  cat > shim.d.ts <<'EOF'
  declare module "mystery";
  EOF
  cat > misuse.ts <<'EOF'
  import thing from "mystery"

  thing.doesNotExist("a", "b")
  EOF
  tsc --noEmit misuse.ts shim.d.ts && echo clean
```

```task
id: wja-precise-catches
title: Replace any with a precise declaration
goal: |
  Work in `~/lab/typing-an-untyped-library/just-any`. Write two files:

  - `clock.d.ts`, with a precise `declare module "clock"` block that exports a default object whose only method is `now(): number`.
  - `bad.ts`, which imports `clock` and prints `clock.noww()`, a deliberate typo.

  The checks run `tsc --noEmit bad.ts clock.d.ts`. One looks for `TS2551` in the output, and the other looks for `Did you mean 'now'`. That is the check that a blanket `any` would have lost.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/just-any
hints:
  - 'The block is `declare module "clock" { const clock: { now(): number }; export default clock }`.'
  - 'Call `clock.noww()`, a deliberate typo for `now`.'
  - 'The error code is `TS2551`.'
checks:
  - name: The precise declaration catches the typo
    run: cd /home/learner/lab/typing-an-untyped-library/just-any && tsc --noEmit bad.ts clock.d.ts 2>&1 | grep -q "TS2551" && echo caught
    expect: caught
  - name: The error suggests the real method
    run: cd /home/learner/lab/typing-an-untyped-library/just-any && tsc --noEmit bad.ts clock.d.ts 2>&1 | grep -q "Did you mean 'now'" && echo yes
    expect: yes
solution: |
  cd ~/lab/typing-an-untyped-library/just-any
  cat > clock.d.ts <<'EOF'
  declare module "clock" {
    const clock: {
      now(): number
    }
    export default clock
  }
  EOF
  cat > bad.ts <<'EOF'
  import clock from "clock"

  console.log(clock.noww())
  EOF
  tsc --noEmit bad.ts clock.d.ts
```
