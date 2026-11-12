---
id: fresh-object-literals
title: Fresh object literals
summary: "Structural typing lets a value carry more members than the target asks for — except in one case the compiler treats specially. An object literal written *directly* at a typed slot is 'fresh', and a fresh literal is checked for excess properties: a member the target does not declare is an error, not ignored. This lesson triggers that `TS2353`, sees the friendlier `TS2561` the compiler gives when the extra name looks like a typo, and shows how assigning the same object through a variable loses its freshness and lets the extra member slip through under the ordinary structural rule."
minutes: 22
objectives:
  - "State the excess-property rule: a fresh object literal may specify only known properties"
  - "Trigger `TS2353` with an object literal that has an extra member"
  - "Recognize `TS2561`, the typo-suggesting variant, when the extra name is close to a real one"
  - "Explain why assigning through a variable bypasses the check"
  - "Know that the same check applies to object-literal function arguments"
sources:
  - title: "TypeScript Handbook: Object Types (Excess Property Checks)"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#excess-property-checks
  - title: "TypeScript Handbook: Interfaces (Excess Property Checks)"
    url: https://www.typescriptlang.org/docs/handbook/interfaces.html#excess-property-checks
resources:
  - title: "tsconfig reference: suppressExcessPropertyErrors"
    url: https://www.typescriptlang.org/tsconfig/#suppressExcessPropertyErrors
    kind: reference
    note: "The compiler flag that disables excess-property checking entirely. Reach for it only to understand what the check costs; leaving it on is what catches the typos this lesson shows."
  - title: "TypeScript Handbook: Object Types (Index Signatures)"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#index-signatures
    kind: docs
    note: "An index signature such as `[key: string]: unknown` makes a type accept arbitrary extra members, which switches excess-property checking off for that type. The deliberate way to allow extras, rather than suppressing the check globally."
---

## The one exception to "more is fine"

Every lesson so far has said that extra members are harmless: a value with more than the target requires still fits, because the target can only ever read what it declared. That is the rule — with a single, deliberate exception. When you assign an **object literal written right at the typed slot**, the compiler also checks that the literal has *no members the target does not declare*. Such a literal is called **fresh**, and a fresh literal may specify only known properties.

Give an `Options` that wants just `width` a literal that also has `height`:

```console runnable
$ mkdir -p ~/lab/assignability-and-variance/fresh

$ cd ~/lab/assignability-and-variance/fresh

$ cat > excess.ts <<'EOF'
interface Options { width: number }
const o: Options = { width: 10, height: 20 }
EOF

$ tsc --noEmit excess.ts
excess.ts(2,33): error TS2353: Object literal may only specify known properties, and 'height' does not exist in type 'Options'.
```

`TS2353` points straight at the extra `height`. By the plain structural rule this would be fine — the object has a `width`, which is everything `Options` needs. But a fresh literal is held to a stricter standard, because a property the target cannot use is almost always a mistake: a typo, a wrong field name, or a leftover from a copy-paste. Catching it at the literal, where you wrote it, is far more useful than silently dropping it.

## When it looks like a typo

The check earns its keep most when the extra name is *close* to a real one. Then the compiler upgrades the message to `TS2561` and suggests the property you probably meant:

```console runnable
$ cat > typo.ts <<'EOF'
interface Config { color?: string }
const c: Config = { colour: "red" }
EOF

$ tsc --noEmit typo.ts
typo.ts(2,21): error TS2561: Object literal may only specify known properties, but 'colour' does not exist in type 'Config'. Did you mean to write 'color'?
```

`color` is **optional**, so without the excess check this would compile to an empty `Config` and the `colour` you actually set would be silently discarded — a bug that never raises its hand. The fresh-literal check turns it into `TS2561`, names the misspelling, and points at the spelling you wanted. This is the single most common reason the exception exists.

## Freshness is lost through a variable

The check applies only to a literal written *directly* at the slot. Put the same object in a variable first and it is no longer fresh — the ordinary structural rule takes over and the extra member is simply ignored:

```console runnable
$ cat > bypass.ts <<'EOF'
interface Options { width: number }
const raw = { width: 10, height: 20 }
const o: Options = raw
console.log(o.width, raw.height)
EOF

$ tsc --noEmit bypass.ts

$ node bypass.ts
10 20
```

`raw` is inferred as `{ width: number; height: number }`. Assigning `raw` to `o` is a plain type-to-type assignment, not a fresh literal, so excess-property checking does not run — `raw` has at least a `width`, so it fits `Options`, and the extra `height` is allowed and still reachable through `raw`. This is not a loophole to reach for; it is what tells you the check is specifically about *literals you write at the slot*, the place a typo would appear. When you genuinely need a type to accept extra members, add an index signature such as `[key: string]: unknown` rather than laundering the value through a variable.

## The same check on arguments

A literal passed **directly as a function argument** is fresh too, and checked the same way — which is where you meet `TS2353` most in real code:

```console runnable
$ cat > arg.ts <<'EOF'
interface Options { width: number }
function resize(o: Options): number {
  return o.width
}
console.log(resize({ width: 10, height: 20 }))
EOF

$ tsc --noEmit arg.ts
arg.ts(5,33): error TS2353: Object literal may only specify known properties, and 'height' does not exist in type 'Options'.
```

Calling `resize({ width: 10, height: 20 })` fails for exactly the reason the assignment did: the argument is a fresh literal, and `height` is not a known property of `Options`. Assign the object to a variable first and the call would compile — same freshness rule, same escape.

```quiz
id: fresh-which-errors
question: "`interface P { x: number }`. Which of these reports an excess-property error?"
options:
  - text: "`const p: P = { x: 1, y: 2 }` — a fresh literal with an extra member"
    correct: true
  - "`const raw = { x: 1, y: 2 }; const p: P = raw` — assigned through a variable"
  - "`const p: P = { x: 1 }` — exactly the declared member"
  - "A `P`-typed value flowing into another `P`-typed slot"
explain: "Only the fresh object literal assigned directly to the typed slot is checked for excess properties, so `{ x: 1, y: 2 }` is `TS2353`. Going through `raw` loses freshness and the extra `y` is ignored by the ordinary structural rule."
```

```mistakes
- **Thinking excess properties are always rejected.** They are rejected only for a *fresh* literal at a typed slot or argument. A value that arrives through a variable keeps its extras silently.
- **Thinking excess properties are always allowed.** The symmetric mistake. The direct-literal case is exactly where more is *not* fine — that is the whole point of the check.
- **Laundering a literal through a variable to silence `TS2353`.** That hides a real typo. If you truly want extra members, add an index signature; if you do not, fix the name.
- **Confusing `TS2353` and `TS2561`.** Same rule: `TS2353` for an unknown property, `TS2561` when the unknown name is close enough to a real one that the compiler suggests the fix.
```

## Practice

```task
id: fresh-excess
title: Trigger an excess-property error
goal: |
  Work in `~/lab/assignability-and-variance/fresh`. Write `point.ts` with an `interface Point { x: number; y: number }` and a `const p: Point = { x: 1, y: 2, z: 3 }` — a fresh literal with the extra member `z`. Confirm the compiler rejects it with `TS2353`.

  Run `tsc --noEmit point.ts` and confirm it reports `TS2353`.
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/fresh
hints:
  - 'Write the object literal directly at the typed slot so it is fresh.'
  - 'The extra member `z` is not declared on `Point`.'
  - 'The error for an unknown property on a fresh literal is `TS2353`.'
checks:
  - name: The extra property on a fresh literal is reported as TS2353
    run: cd /home/learner/lab/assignability-and-variance/fresh && tsc --noEmit point.ts 2>&1 | grep -q 'TS2353' && echo found
    expect: found
solution: |
  cd ~/lab/assignability-and-variance/fresh
  cat > point.ts <<'EOF'
  interface Point { x: number; y: number }
  const p: Point = { x: 1, y: 2, z: 3 }
  EOF
  tsc --noEmit point.ts
```

```task
id: fresh-bypass
title: Lose freshness through a variable
goal: |
  Still in `~/lab/assignability-and-variance/fresh`, write `thaw.ts` that defines the same `interface Point { x: number; y: number }`, builds `const data = { x: 1, y: 2, z: 3 }` (with the extra `z`), assigns `const p: Point = data`, and prints `p.x + p.y`.

  The file must type-check with a bare `tsc --noEmit`, and running it must print exactly:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/fresh
hints:
  - 'Put the object in `data` first, so what you assign to `p` is a variable, not a fresh literal.'
  - 'The extra `z` is ignored once freshness is lost — the assignment type-checks.'
  - 'Print `p.x + p.y`, which is `1 + 2`.'
checks:
  - name: The variable-laundered assignment type-checks
    run: cd /home/learner/lab/assignability-and-variance/fresh && tsc --noEmit thaw.ts && echo clean
    expect: clean
  - name: Running it sums the two declared members
    run: cd /home/learner/lab/assignability-and-variance/fresh && node thaw.ts
    expect: '3'
solution: |
  cd ~/lab/assignability-and-variance/fresh
  cat > thaw.ts <<'EOF'
  interface Point { x: number; y: number }
  const data = { x: 1, y: 2, z: 3 }
  const p: Point = data
  console.log(p.x + p.y)
  EOF
  node thaw.ts
```
