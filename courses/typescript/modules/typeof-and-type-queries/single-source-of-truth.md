---
id: single-source-of-truth
title: "A single source of truth"
summary: "The theme under every lesson in this module is one rule: when a type and a value describe the same thing, write one and derive the other, so they cannot drift apart. Usually the value is the source and the type follows it with `typeof`. This lesson shows the drift a hand-written type invites, replaces it with a derived one, and proves the derived type stays honest — add a field to the value and every value of the type must account for it, caught at compile time."
minutes: 23
objectives:
  - "Explain how a hand-written type drifts from the value it mirrors"
  - "Derive the type from the value so the two stay in sync"
  - "See a missing field caught because the type is derived, not hand-written"
  - "Choose the value as the source of truth when it is the thing that changes"
  - "Know the boundary: derived types describe trusted values, not unchecked input"
sources:
  - title: "TypeScript Handbook: The typeof type operator"
    url: https://www.typescriptlang.org/docs/handbook/2/typeof-types.html
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
resources:
  - title: "TypeScript Handbook: Type inference"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html
    kind: reference
    note: "The inference that `typeof` reads back. Deriving a type is only as precise as the value's inferred type, so the inference rules decide what you get."
  - title: "MDN: const"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/const
    kind: docs
    note: "A `const` is the usual source of truth, because its inferred type is the most specific. The runtime half of why deriving from a `const` gives better types than from a `let`."
---

## Two descriptions drift apart

Here is the problem this module quietly solves. You have a configuration value, and you also write a type for it, by hand:

```text
type Config = { retries: number; timeout: number }
const defaults = { retries: 3, timeout: 5000, verbose: false }
```

These already disagree — `defaults` has a `verbose` field the type forgot — and nothing flags it, because `defaults` satisfies the narrower `Config` just fine. Every time either one changes, someone has to remember to change the other. That is two sources of truth for one fact, and they drift.

## Derive the type from the value

The fix is to stop writing the type by hand and derive it from the value with `typeof`. Now there is one definition — the value — and the type is whatever the value is:

```console runnable
$ mkdir -p ~/lab/typeof-and-type-queries

$ cd ~/lab/typeof-and-type-queries

$ cat > config.ts <<'EOF'
const defaultConfig = {
  retries: 3,
  timeout: 5000,
  verbose: false,
}

type Config = typeof defaultConfig

function describe(c: Config): string {
  return `retries=${c.retries} timeout=${c.timeout} verbose=${c.verbose}`
}

console.log(describe(defaultConfig))
console.log(describe({ retries: 1, timeout: 1000, verbose: true }))
EOF

$ node config.ts
retries=3 timeout=5000 verbose=false
retries=1 timeout=1000 verbose=true
```

`Config` is `typeof defaultConfig`. The function `describe` takes a `Config` and never writes the shape itself. Both calls type-check and run, printing the two configs. There is exactly one place the fields are listed — `defaultConfig` — and the type tracks it.

```quiz
id: sst-why-derive
question: "Why derive `type Config = typeof defaultConfig` instead of writing the `Config` type by hand?"
options:
  - text: "So there is one source of truth — the type cannot drift out of step with the value"
    correct: true
  - "Because a hand-written type is slower to compile"
  - "Because `typeof` makes the value immutable"
  - "Because a hand-written object type is not allowed in strict mode"
explain: "A hand-written type duplicates the value's shape, and the two must be kept in step by hand. Deriving the type with `typeof` means the value is the only definition; the type is computed from it and always matches."
```

## The derived type stays honest

Because the type is computed from the value, growing the value grows the type — and anything that builds a value of that type is now held to the new shape. Add `verbose` to the config, and a value that omits it is rejected:

```console runnable
$ cat > strict.ts <<'EOF'
const defaults = { retries: 3, timeout: 5000, verbose: false }
type Config = typeof defaults
const custom: Config = { retries: 1, timeout: 1000 }
EOF

$ tsc --noEmit strict.ts
strict.ts(3,7): error TS2741: Property 'verbose' is missing in type '{ retries: number; timeout: number; }' but required in type '{ retries: number; timeout: number; verbose: boolean; }'.
```

`custom` left out `verbose`, and because `Config` is derived from a value that *has* `verbose`, the compiler requires it — `TS2741`. With a hand-written type you might have forgotten to add `verbose` to the type at all, and this mistake would have slipped through. Deriving makes the omission impossible: the value is the specification.

```quiz
id: sst-which-source
question: "You have a list of allowed statuses that changes often, and a type that must match it. Which should be the source of truth?"
options:
  - text: "The value (the list), with the type derived from it by `typeof` and indexing"
    correct: true
  - "The type, with the list written separately to match"
  - "Neither — write both and add a test that compares them"
  - "Whichever is shorter to type"
explain: "Make the thing that actually changes — the data — the single definition, and derive the type from it. Then a change to the list updates the type automatically. Writing both and reconciling them is the drift you are trying to avoid."
```

## Where deriving stops

One boundary is worth stating. Deriving a type from a value works because the value is *known* at compile time — a `const` config, a frozen table. It is the right tool for trusted, in-program data. It is the wrong tool for data arriving from outside — a parsed JSON payload, a network response — because there is no compile-time value to derive from, only a runtime one you have not checked. That is the job of runtime validation, covered in [[runtime-validation]]: check the shape as the data comes in, then work with a real type. Inside the program, derive; at the boundary, validate.

```mistakes
- **Keeping a hand-written type beside the value it mirrors.** The two drift. Derive the type from the value and delete the duplicate.
- **Deriving from a `let` or a mutable value.** The inferred type is widened, so the derived type is loose. Freeze the source in a `const` (and `as const` when you need literals).
- **Deriving a type from untrusted input.** There is no compile-time value for a network response. Validate it at runtime instead; `typeof` is for values you already have.
- **Making the type the source when the data is what changes.** If the list of values changes often, that list is the source. Derive the type from it, not the other way around.
```

## Practice

```task
id: sst-derive-and-run
title: One source of truth for a config
goal: |
  Work in `~/lab/typeof-and-type-queries`. Write `app.ts` with a `const settings = { name: "duck", port: 8080, debug: false }`, a `type Settings = typeof settings`, and a function `summary(s: Settings): string` that returns `s.name + ":" + s.port`. Print `summary(settings)`.

  The file must type-check, and running it must print exactly:

  ```
  duck:8080
  ```
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'Let `settings` infer its type — do not annotate it.'
  - 'Derive `type Settings = typeof settings`; the function takes a `Settings`.'
  - 'Return `s.name + ":" + s.port` and print `summary(settings)`.'
checks:
  - name: The file type-checks cleanly
    run: cd /home/learner/lab/typeof-and-type-queries && tsc --noEmit app.ts && echo clean
    expect: clean
  - name: The type is derived from the value
    run: cd /home/learner/lab/typeof-and-type-queries && grep -q 'typeof settings' app.ts && echo ok
    expect: ok
  - name: Running it prints the summary
    run: cd /home/learner/lab/typeof-and-type-queries && node app.ts
    expect: 'duck:8080'
solution: |
  cd ~/lab/typeof-and-type-queries
  cat > app.ts <<'EOF'
  const settings = { name: "duck", port: 8080, debug: false }
  type Settings = typeof settings
  function summary(s: Settings): string {
    return s.name + ":" + s.port
  }
  console.log(summary(settings))
  EOF
  tsc --noEmit app.ts
  node app.ts
```

```task
id: sst-catch-drift
title: Let the derived type catch a gap
goal: |
  Still in `~/lab/typeof-and-type-queries`, write `guard.ts` with a `const base = { host: "localhost", port: 80, tls: false }`, a `type Base = typeof base`, and a value `const partial: Base = { host: "x", port: 90 }` that leaves out one field.

  Run `tsc --noEmit guard.ts` and confirm the derived type requires the missing field:

  ```
  guard.ts(3,7): error TS2741: Property 'tls' is missing in type '{ host: string; port: number; }' but required in type '{ host: string; port: number; tls: boolean; }'.
  ```
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'Derive `type Base = typeof base` from the full value.'
  - 'Build `partial` missing the `tls` field.'
  - 'The error is `TS2741`, naming the missing property.'
checks:
  - name: The derived type reports the missing field
    run: cd /home/learner/lab/typeof-and-type-queries && tsc --noEmit guard.ts 2>&1 | grep -q "Property 'tls' is missing" && echo ok
    expect: ok
solution: |
  cd ~/lab/typeof-and-type-queries
  cat > guard.ts <<'EOF'
  const base = { host: "localhost", port: 80, tls: false }
  type Base = typeof base
  const partial: Base = { host: "x", port: 90 }
  EOF
  tsc --noEmit guard.ts
```
