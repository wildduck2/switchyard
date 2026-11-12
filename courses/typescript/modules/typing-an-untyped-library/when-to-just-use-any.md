---
id: when-to-just-use-any
title: "When to just use any"
summary: "A one-line `declare module \"pkg\";` with an empty body silences `TS7016` by typing the whole module `any` — and with it goes every typo check, every wrong-argument error, all autocomplete. This lesson watches nonsense compile under a blanket declaration, then watches a five-line precise declaration catch the same typo as `TS2551`, and draws the line: `any` is a deliberate, commented, local decision for a boundary you validate or a corner you rarely touch — not a reflex, and almost never better than typing just the few members you actually use."
minutes: 24
objectives:
  - "Silence `TS7016` with a blanket `declare module \"pkg\";` and know it types the module `any`"
  - "See that `any` compiles typos and wrong types that a precise declaration rejects"
  - "Prefer a minimal precise declaration of the members you use over a blanket `any`"
  - "Name the cases where `any` is a reasonable deliberate choice"
  - "Prefer `unknown` plus validation at a data boundary over `any`"
sources:
  - title: "TypeScript Handbook: The any type"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#any
  - title: "TypeScript Handbook: Shorthand ambient modules"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#shorthand-ambient-modules
  - title: "TSConfig reference: noImplicitAny"
    url: https://www.typescriptlang.org/tsconfig/#noImplicitAny
resources:
  - title: "TSConfig reference: strict"
    url: https://www.typescriptlang.org/tsconfig/#strict
    kind: reference
    note: "`strict` turns on `noImplicitAny`, which is what makes an untyped import an error rather than a silent `any`. A blanket declaration is how you opt a single module back out — deliberately."
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The alternative to `any` at a data boundary: take the value as `unknown` and narrow it with real checks, so the untyped edge is contained instead of spreading."
---

## The blanket declaration

Every untyped-dependency fix so far has described the library's shape. There is also a way to describe *nothing*: a shorthand ambient module — `declare module "pkg";` with no body — which silences `TS7016` by typing the entire module as `any`.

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

It compiles — exit 0 — and look at what it let through. `chart.renderr(1, 2, 3)` calls a method that does not exist, with three arguments, and `const x: number = chart.render()` assigns the result to a `number` with no idea whether `render` returns a number. Both are fine to the compiler, because `chart` is `any`: every access off `any` is `any`, and `any` is assignable to everything. The blanket declaration did not type the module — it switched type-checking *off* for it.

This is a genuine, explicit `any`, which is why `noImplicitAny` allows it: you asked for it. The implicit `any` that `TS7016` refuses is the one you did *not* ask for. But the practical effect at every call site is the same — no checking at all.

```quiz
id: wja-blanket
question: "You add `declare module \"wildchart\";` with an empty body and the `TS7016` goes away. What did it do to the module's type?"
options:
  - text: "Typed the whole module as `any`, so every use of it is unchecked"
    correct: true
  - "Inferred the module's real shape from its JavaScript"
  - "Typed the module as `unknown`, forcing you to narrow before use"
  - "Left the module untyped but suppressed only the `TS7016` error"
explain: "A shorthand ambient module `declare module \"name\";` types the module as `any`. The error disappears because you explicitly accepted `any`, but every property access and call on the import is now unchecked."
```

## What the checking was buying

To see the cost, describe the module properly — just the one method you actually use — and make the same typo:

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

`TS2551`, with the fix suggested — *did you mean `render`?* The precise declaration is only five lines, yet it catches the typo at compile time, drives autocomplete, and documents the one method you call. Under the blanket `any`, that same typo sailed through to become a runtime `chart.renderr is not a function`. That is the trade in one screen: a few lines of declaration against every mistake moving from compile time to runtime.

```quiz
id: wja-precise-wins
question: "A library ships no types and you call three of its functions. What is usually the best move?"
options:
  - text: "Write a small declaration typing just those three functions — most of the safety for little effort"
    correct: true
  - "Blanket `declare module \"lib\";` so the whole thing is `any`"
  - "Cast every call to `any` individually at the call site"
  - "Avoid the library until someone publishes `@types` for it"
explain: "You only need types for the API surface you touch. A minimal precise declaration of the members you use gives you checking and autocomplete there for a few lines, and it beats a blanket `any` in nearly every case."
```

## When any is actually the right call

`any` is a tool, not a sin — but a deliberate, local one. The cases where a blanket declaration or a targeted `any` is reasonable:

- **A large library touched at one or two call sites.** Fully typing a sprawling API to call it twice is hours of work for almost no return. Type those two calls precisely if you can; blanket-`any` the rest.
- **A boundary you validate anyway.** If the value comes in untyped and you immediately validate it — parsing a response, checking a schema — the `any` is contained at the edge and everything past the check is typed. Better still, take it as `unknown` and narrow; see [[runtime-validation]].
- **Mid-migration.** When moving a JavaScript codebase to TypeScript, a blanket declaration unblocks the build now so you can tighten module by module later. That whole workflow is [[migrating-js-to-ts]].
- **A genuinely dynamic API** whose shape precise types cannot express. Rare, but real.

What makes any of these acceptable is that the decision is *scoped and visible*: one module, one call site, with a comment saying why, not a reflex reached for the moment an error appears. An `any` that leaks — returned from a function, stored in a shared structure — stops being local and quietly disables checking far from where you wrote it.

And when the untyped value is *data* rather than an API — a parsed payload, user input — reach for `unknown` instead of `any`. `unknown` also accepts anything, but it forces a check before use, so the untyped edge is contained rather than spreading. `any` gives up; `unknown` postpones the question until you can answer it safely. The full declaration-writing toolkit these choices sit alongside is [[declaration-files]].

```mistakes
- **Reaching for a blanket `declare module` the instant you see `TS7016`.** It is the maximum-scope fix. Try the `@types` install and a small precise declaration first; blanket-`any` is the last resort, not the first.
- **Letting an `any` escape its boundary.** Returning `any` from a function or storing it in shared state spreads unchecked types through code that never opted in. Contain it: narrow or assert to a real type before it leaves the edge.
- **Using `any` for untyped data instead of `unknown`.** `any` lets the bad value flow everywhere; `unknown` forces a validating check first. For parsed or external data, `unknown` plus narrowing is the safer default.
- **No comment on a deliberate `any`.** Six months later nobody can tell a considered `any` from a lazy one. A one-line note on why checking is off here is what keeps it a decision rather than a leak.
```

## Practice

```task
id: wja-blanket-compiles
title: Watch a blanket any compile nonsense
goal: |
  Work in `~/lab/typing-an-untyped-library/just-any`. Write `shim.d.ts` with a blanket `declare module "mystery";`. Then `misuse.ts` that imports `thing` from `"mystery"` and calls a made-up method with wrong arguments, e.g. `thing.doesNotExist("a", "b")`. Confirm `tsc --noEmit misuse.ts shim.d.ts` compiles cleanly (exit 0) despite the nonsense — because the module is `any`.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/just-any
hints:
  - 'The blanket declaration is exactly `declare module "mystery";` with no body.'
  - 'Call any method name you like on the import; `any` accepts all of them.'
  - 'A clean compile prints nothing; capture `echo "exit $?"`.'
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
  Still in `~/lab/typing-an-untyped-library/just-any`, write `clock.d.ts` with a precise `declare module "clock"` exporting a default object whose only method is `now(): number`. Then `bad.ts` that imports it and calls a mistyped `clock.noww()`. Confirm `tsc --noEmit bad.ts clock.d.ts` reports `TS2551` for the typo — the check a blanket `any` would have lost.
setup: |
  mkdir -p /home/learner/lab/typing-an-untyped-library/just-any
hints:
  - 'The block is `declare module "clock" { const clock: { now(): number }; export default clock }`.'
  - 'Call `clock.noww()` — a deliberate typo for `now`.'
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
