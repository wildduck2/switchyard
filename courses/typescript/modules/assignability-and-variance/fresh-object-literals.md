---
id: fresh-object-literals
title: Fresh object literals
summary: "Structural typing lets a value have more members than the target asks for, with one exception. An object literal written directly where a typed value is expected is fresh, and the compiler checks a fresh literal for excess properties. A member that the target does not declare is then an error. This lesson triggers that `TS2353` error and reads the `TS2561` error that the compiler gives when the extra name looks like a typo. It also shows that the same object assigned through a variable is no longer fresh, so the ordinary structural rule allows the extra member."
minutes: 22
objectives:
  - "State the excess-property rule, which says that a fresh object literal may specify only known properties"
  - "Trigger `TS2353` with an object literal that has an extra member"
  - "Recognize `TS2561`, the typo-suggesting variant, when the extra name is close to a real one"
  - "Explain why assigning through a variable skips the check"
  - "Know that the same check applies to object-literal function arguments"
sources:
  - title: "TypeScript Handbook: Object Types (Excess Property Checks)"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#excess-property-checks
  - title: "TypeScript Handbook: Interfaces (Excess Property Checks)"
    url: https://www.typescriptlang.org/docs/handbook/interfaces.html#excess-property-checks
resources:
  - title: "TypeScript 2.4 release notes: Weak type detection"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-4.html#weak-type-detection
    kind: reference
    note: "The release that added the `TS2559` check for types whose members are all optional. It explains why a value that shares no member with such a type is rejected even when it is not fresh."
  - title: "TypeScript Handbook: Object Types (Index Signatures)"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#index-signatures
    kind: docs
    note: "The handbook section on index signatures. An index signature such as `[key: string]: unknown` makes a type accept any extra members, which turns the excess-property check off for that type. It is the intended way to allow extra members."
---

## When extra members are an error

The lessons so far have said that extra members do no harm. A value with more members than the target requires still fits, because code that uses the target can only read the members that the target declares. There is one exception. When you assign an object literal directly to a typed variable, the compiler also checks that the literal has no members that the target does not declare. Such a literal is called *fresh*, and a fresh literal may specify only known properties.

Here, `Options` declares only `width`, and the literal also has `height`:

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

`TS2353` names the extra property, and the position `(2,33)` points at `height`. By the plain structural rule, this assignment would be fine, because the object has a `width`, which is everything that `Options` needs. A fresh literal is held to a stricter rule, because a property that the target does not declare is usually a mistake, such as a typo, a wrong field name or a leftover from copied code. Nothing can read `height` through `o`, so the compiler reports it where you wrote it.

## When it looks like a typo

The check is most useful when the extra name is close to a real one. The compiler then reports `TS2561` instead and suggests the property that you probably meant:

```console runnable
$ cat > typo.ts <<'EOF'
interface Config { color?: string; width?: number }
const c: Config = { colour: "red", width: 100 }
EOF

$ tsc --noEmit typo.ts
typo.ts(2,21): error TS2561: Object literal may only specify known properties, but 'colour' does not exist in type 'Config'. Did you mean to write 'color'?
```

The position `(2,21)` points at `colour`, and the message suggests `color`. Both members of `Config` are optional, so the object is missing nothing that `Config` requires, and only the excess check catches the misspelling. The handbook explains the check with the same example.

## Freshness is lost through a variable

The check applies only to a literal that is written directly where the typed value is expected. Put the same object in a variable first, and it is no longer fresh. The ordinary structural rule then applies, and the compiler ignores the extra member:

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

`raw` is inferred as `{ width: number; height: number }`. The assignment `const o: Options = raw` assigns a variable, not a fresh literal, so the excess-property check does not run. `raw` has a `width`, so it fits `Options`. The extra `height` is allowed, and the program reads it through `raw` and prints `10 20`.

The same route hides the misspelling from the previous section:

```console runnable
$ cat > typo-var.ts <<'EOF'
interface Config { color?: string; width?: number }
const raw = { colour: "red", width: 100 }
const c: Config = raw
console.log(c.color, c.width)
EOF

$ tsc --noEmit typo-var.ts

$ node typo-var.ts
undefined 100
```

`tsc` accepts the assignment, and `c.color` is `undefined` at runtime, because the object has `colour`, not `color`. The `width` member matters here. If `Config` declared only `color`, the variable version would fail too, with `TS2559: Type '{ colour: string; }' has no properties in common with type 'Config'`. A type whose members are all optional rejects a value that shares none of them.

Do not use a variable to get around the check. When a type needs to accept extra members, add an index signature such as `[key: string]: unknown` to it.

## The same check on arguments

A literal passed directly as a function argument is fresh too, and the compiler checks it the same way. In real code, this is a common place to meet `TS2353`:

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

The call `resize({ width: 10, height: 20 })` fails for the same reason as the assignment. The argument is a fresh literal, and `height` is not a known property of `Options`. The position `(5,33)` points at `height` inside the call. With the object in a variable first, the call would compile, because the variable is not fresh.

```quiz
id: fresh-which-errors
question: "`interface P { x: number }`. Which of these reports an excess-property error?"
options:
  - text: "`const p: P = { x: 1, y: 2 }`, because a fresh literal has an extra member"
    correct: true
  - "`const raw = { x: 1, y: 2 }; const p: P = raw`, because `raw` has the extra member `y`"
  - "`const p: P = { x: 1 }`, because every fresh literal is checked for excess properties"
  - "A variable of type `P` assigned to another variable of type `P`, because the compiler checks every assignment for excess properties"
explain: "Only a fresh object literal is checked for excess properties, so `{ x: 1, y: 2 }` gives `TS2353`. `raw` is not fresh, so the ordinary structural rule ignores its extra `y`. `{ x: 1 }` is fresh but has no extra member, and a variable of type `P` is not fresh either."
```

```mistakes
- **Thinking that excess properties are always rejected.** They are rejected only for a fresh literal that is assigned to a typed variable or passed as an argument. A value that comes from a variable keeps its extra members without an error.
- **Thinking that excess properties are always allowed.** This is the opposite mistake. A fresh literal is the one case where extra members are an error, and that case is the reason for the check.
- **Moving a literal into a variable to silence `TS2353`.** That hides a real typo. If you want extra members, add an index signature. If you do not, fix the name.
- **Confusing `TS2353` and `TS2561`.** They report the same rule. `TS2353` reports an unknown property, and `TS2561` reports one whose name is close enough to a real one that the compiler suggests the fix.
```

## Practice

```task
id: fresh-excess
title: Trigger an excess-property error
goal: |
  Work in `~/lab/assignability-and-variance/fresh`. Write `point.ts` with an interface `Point { x: number; y: number }` and a constant `const p: Point = { x: 1, y: 2, z: 3 }`, a fresh literal with the extra member `z`. Run `tsc --noEmit point.ts`, and confirm that the compiler rejects the literal with `TS2353`.

  The check runs `tsc --noEmit point.ts`, and its output must mention `TS2353`.
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/fresh
hints:
  - 'Write the object literal directly in the declaration of `p`, so that it is fresh.'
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
  Still in `~/lab/assignability-and-variance/fresh`, write `thaw.ts` with the same interface `Point { x: number; y: number }`, a constant `const data = { x: 1, y: 2, z: 3 }` with the extra member `z` and a constant `const p: Point = data`. Print `p.x + p.y`.

  The file must type-check with `tsc --noEmit`, and the output must be exactly:

  ```
  3
  ```
setup: |
  mkdir -p /home/learner/lab/assignability-and-variance/fresh
hints:
  - 'Put the object in `data` first, so that you assign a variable to `p`, not a fresh literal.'
  - 'A variable is not fresh, so the compiler ignores the extra `z`, and the assignment type-checks.'
  - 'Print `p.x + p.y`, which is `1 + 2`.'
checks:
  - name: The assignment through a variable type-checks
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
