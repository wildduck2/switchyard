---
id: single-source-of-truth
title: "A single source of truth"
summary: "Every lesson in this module follows one rule: when a type and a value describe the same thing, write one and derive the other, so they cannot drift apart. Usually the value is the source and the type follows it with `typeof`. This lesson shows the drift a hand-written type invites, replaces it with a derived type and shows that the derived type keeps up. Add a field to the value, and the compiler requires it in every value of the type."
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
    note: "How the compiler infers the types that `typeof` reads back. A derived type is only as precise as the value's inferred type, so the inference rules decide what you get."
  - title: "MDN: const"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/const
    kind: docs
    note: "A `const` is the usual source of truth. Its binding cannot be reassigned, so a `const` holding a primitive keeps the literal type that a `let` would widen. This page covers the runtime side of `const`."
---

## Two descriptions drift apart

This module solves a common problem. You have a configuration value, and you also write a type for it by hand:

```text
type Config = { retries: number; timeout: number }
const defaults = { retries: 3, timeout: 5000, verbose: false }
```

These already disagree, because `defaults` has a `verbose` field the type forgot, and nothing flags it. `defaults` still fits the narrower `Config`, because an extra property on a variable is allowed wherever a `Config` is expected. Every time either one changes, someone has to remember to change the other. That is two sources of truth for one fact, and they drift apart.

## Derive the type from the value

The fix is to stop writing the type by hand and derive it from the value with `typeof`. Now there is one definition, the value, and the type is whatever the value is:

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

`Config` is `typeof defaultConfig`. The function `describe` takes a `Config` and never writes the shape itself. Both calls type-check and run, and print the two configs. The fields are listed in exactly one place, `defaultConfig`, and the type follows it.

```quiz
id: sst-why-derive
question: "Why derive `type Config = typeof defaultConfig` instead of writing the `Config` type by hand?"
options:
  - text: "So there is one source of truth, and the type cannot drift out of step with the value"
    correct: true
  - "Because a hand-written type is slower to compile"
  - "Because `typeof` makes the value immutable"
  - "Because a hand-written object type is not allowed in strict mode"
explain: "A hand-written type duplicates the value's shape, and the two must be kept in step by hand. Deriving the type with `typeof` means the value is the only definition. The type is computed from it and always matches."
```

## The derived type keeps up with the value

Because the type is computed from the value, a new field in the value is a new field in the type, and anything that builds a value of that type must match the new shape. Add `verbose` to the config, and a value that leaves it out is rejected:

```console runnable
$ cat > strict.ts <<'EOF'
const defaults = { retries: 3, timeout: 5000, verbose: false }
type Config = typeof defaults
const custom: Config = { retries: 1, timeout: 1000 }
EOF

$ tsc --noEmit strict.ts
strict.ts(3,7): error TS2741: Property 'verbose' is missing in type '{ retries: number; timeout: number; }' but required in type '{ retries: number; timeout: number; verbose: boolean; }'.
```

`custom` left out `verbose`, and because `Config` is derived from a value that has `verbose`, the compiler requires it and reports `TS2741`. With a hand-written type, you might have forgotten to add `verbose` to the type at all, and this mistake would have slipped through. Deriving the type rules that out, because the value is the specification.

```quiz
id: sst-which-source
question: "You have a list of allowed statuses that changes often, and a type that must match it. Which should be the source of truth?"
options:
  - text: "The value, the list itself, with the type derived from it by `typeof` and indexing"
    correct: true
  - "The type, with the list written separately to match"
  - "Neither, and instead write both and add a test that compares them"
  - "Whichever is shorter to type"
explain: "Make the data, the thing that changes, the single definition, and derive the type from it. Then a change to the list updates the type automatically. Writing both and keeping them in step by hand is the drift you are trying to avoid."
```

## Where deriving stops

Deriving a type from a value has a limit. It works because the value is known at compile time, such as a `const` config or a frozen table, so it suits trusted data defined in the program. It does not suit data arriving from outside, such as a parsed JSON payload or a network response, because there is no compile-time value to derive from, only a runtime one you have not checked. That is the job of runtime validation, which [[runtime-validation]] covers: check the shape as the data comes in, then work with a real type. Inside the program, derive the type, and at the boundary, validate the data.

```mistakes
- **Keeping a hand-written type beside the value it mirrors.** The two drift apart. Derive the type from the value and delete the duplicate.
- **Deriving from a `let` or a mutable value.** The inferred type is widened, so the derived type is loose. Freeze the source in a `const`, with `as const` when you need literals.
- **Deriving a type from untrusted input.** There is no compile-time value for a network response. Validate it at runtime instead, because `typeof` is for values you already have.
- **Making the type the source when the data is what changes.** If the list of values changes often, that list is the source. Derive the type from it, not the other way around.
```

## Practice

```task
id: sst-derive-and-run
title: One source of truth for a config
goal: |
  Work in `~/lab/typeof-and-type-queries`. Write `app.ts` with a `const settings = { name: "duck", port: 8080, debug: false }`, a `type Settings = typeof settings` and a function `summary(s: Settings): string` that returns `s.name + ":" + s.port`. Print `summary(settings)`.

  The file must type-check, and running it must print exactly:

  ```
  duck:8080
  ```
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'Let `settings` infer its type: do not annotate it.'
  - 'Derive `type Settings = typeof settings`, and make the function take a `Settings`.'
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
  Still in `~/lab/typeof-and-type-queries`, write `guard.ts` with a `const base = { host: "localhost", port: 80, tls: false }`, a `type Base = typeof base` and a value `const partial: Base = { host: "x", port: 90 }` that leaves out one field.

  Run `tsc --noEmit guard.ts` and confirm that the derived type requires the missing field:

  ```
  guard.ts(3,7): error TS2741: Property 'tls' is missing in type '{ host: string; port: number; }' but required in type '{ host: string; port: number; tls: boolean; }'.
  ```
setup: |
  mkdir -p /home/learner/lab/typeof-and-type-queries
hints:
  - 'Derive `type Base = typeof base` from the full value.'
  - 'Build `partial` without the `tls` field.'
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
