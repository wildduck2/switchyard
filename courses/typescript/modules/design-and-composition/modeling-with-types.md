---
id: modeling-with-types
title: "Modeling with types"
summary: "The strongest thing that a type system can do for a design is refuse to represent a state that should never exist, such as a request that is loading, errored and done all at once. This lesson takes a model built from loose flags that lets those contradictions compile and replaces it with a discriminated union, where each state carries exactly its own data. It narrows the union with a `switch` and adds a `never` check that turns every forgotten case into a compile error, including the moment that you add a new variant, with real output from `tsc`."
minutes: 28
objectives:
  - "Spot a model where illegal states are representable, and why that invites bugs"
  - "Replace flags with a discriminated union so each state carries exactly its own fields"
  - "Narrow a union by its discriminant, and read a field only in the member that has it"
  - "Add an exhaustiveness check with `never`, so that a missing case fails to compile"
  - "See the `never` check flag a forgotten case automatically when a new variant is added"
sources:
  - title: "TypeScript Handbook: Narrowing (discriminated unions)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "TypeScript Handbook: Narrowing (exhaustiveness checking with never)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
  - title: "TypeScript Handbook: Everyday Types (union types)"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
resources:
  - title: "TypeScript Handbook: Unions and Intersection Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#intersection-types
    kind: reference
    note: "The full reference for building composite object types, the raw material that a discriminated union is assembled from."
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#never
    kind: reference
    note: "What `never` means and where it comes from. It is the type with no values, which is exactly what an exhaustive switch should have left over."
---

## Make illegal states unrepresentable

Most of the bugs that survive a type checker are not type errors. They are impossible states that the types allowed anyway. A design goal that pays for itself over and over is to shape your types so that the bad states cannot even be written down. If a value cannot be constructed, no code has to defend against it, no test has to cover it and no reviewer has to notice that it was missing.

The classic example is a model of an asynchronous request built from separate flags. It looks reasonable.

```console runnable
$ mkdir -p ~/lab/design/model

$ cd ~/lab/design/model

$ cat > flags.ts <<'EOF'
type Req = { loading: boolean; error?: string; data?: string }
const bad: Req = { loading: true, error: "boom", data: "hi" }
console.log(bad.data!.toUpperCase())
EOF
```

These commands print nothing. Type-check the file.

```console
$ tsc --noEmit flags.ts
```

`tsc` prints nothing and exits with `0`, so the file compiles cleanly. That is the problem. The value `bad` says that the request is loading, and has an error, and has data, three things that can never be true together, and the type `Req` accepts it. Run it with `tsx`, and it even prints `HI`.

The model allows `2 × 2 × 2 = 8` combinations of its fields, but the domain has only three real states, which are loading, errored and succeeded. The other five are nonsense that the type invited in. Every function that reads a `Req` now has to decide what to do when `loading` is true and `error` is set, because the type says that it can happen. The `!` in `bad.data!` is a non-null assertion, and it is the kind of lie that such a model forces you to tell.

## One shape per state

A *discriminated union* fixes this by giving each state its own object type, carrying exactly the data that the state has. All of the members share one common literal field, the *discriminant*, which says which state it is.

```console runnable
$ cat > state.ts <<'EOF'
type Req =
  | { status: "loading" }
  | { status: "error"; error: string }
  | { status: "ok"; data: string }

function render(r: Req): string {
  switch (r.status) {
    case "loading":
      return "..."
    case "error":
      return "! " + r.error
    case "ok":
      return r.data
  }
}
console.log(render({ status: "ok", data: "hi" }))
console.log(render({ status: "loading" }))
EOF
```

```console
$ tsx state.ts
hi
...
```

The first call passes the `ok` state, so `render` returns its `data`, `hi`. The second passes the loading state, so it returns `...`.

Now count the states. There are exactly three, and each one carries only what belongs to it. The loading state has no `error` and no `data`. Those fields do not exist on it, so you cannot set them and cannot read them. The error state has an `error` and only an `error`. The contradiction from the flag model can no longer be written, because no shape in this union has both `error` and `data`. Try `const x: Req = { status: "loading", error: "boom", data: "hi" }`, and `tsc` reports `error TS2353: Object literal may only specify known properties, and 'error' does not exist in type '{ status: "loading"; }'`. The set of values that the type allows finally matches the domain. [[unions-and-literals]] covers how literal types such as `"loading"` build these unions.

## Narrowing to the right member

The `switch` above is not just control flow, because each `case` is a narrowing. Inside `case "ok":`, TypeScript knows that `r` is the `{ status: "ok"; data: string }` member, so `r.data` is available and typed `string`. Inside `case "loading":`, it knows that there is no `data`, so reaching for it would be an error. The discriminant is what makes this work. `status` is a different literal in every member, so testing it tells the compiler exactly which shape you have.

That is also why you cannot read a field before you have narrowed to a member that has it.

```console
$ cat > wrongfield.ts <<'EOF'
type Req =
  | { status: "loading" }
  | { status: "ok"; data: string }
function f(r: Req) {
  return r.data
}
EOF

$ tsc --noEmit wrongfield.ts
wrongfield.ts(5,12): error TS2339: Property 'data' does not exist on type 'Req'.
  Property 'data' does not exist on type '{ status: "loading"; }'.
```

The first line is TS2339 at `data` on line 5, which says that `data` does not exist on `Req`. The indented line gives the reason, which is that the loading member has no `data`. A property is readable on a union only if every member has it. The compiler lets you touch `data` only after you have proven, by checking `status`, that you are in the `ok` member. That rejection is the model protecting you, because the one place where `data` might be absent is the one place where the type stops you from assuming that it is there. [[narrowing]] and [[type-guards-and-assertions]] go deeper on the ways that a union narrows.

```quiz
id: mwt-discriminant
question: "In the union `{ status: \"loading\" } | { status: \"ok\"; data: string }`, why can't you read `r.data` without first checking `r.status`?"
options:
  - text: "`data` exists on only one member, so it might be absent, because a property is readable on a union only when every member has it, and checking `status` proves which member you have"
    correct: true
  - "`data` is private until the object is fully constructed, because unions hide fields"
  - "`status` must be read before any other property, because of a syntax rule"
  - "The union erases every field except the discriminant, because of how unions compile"
explain: "A property is accessible on a union only if it is present on every member. `data` is on the `ok` member but not the `loading` member, so it is out of reach on the bare union. Testing `status` narrows `r` to a single member, and then the fields of that member become available."
```

## Exhaustiveness with `never`

The `switch` in `state.ts` covers every state, but nothing forces a `switch` to. Leave the `error` case out of `render`, and the compiler does notice, because the function promises a `string` and can now fall off the end. It reports `error TS2366: Function lacks ending return statement and return type does not include 'undefined'`. That error points at the return type, though, not at the case that you forgot. In a function that returns `void`, such as one that only logs each state, a missing case is not reported at all.

The fix uses `never`, the type with no values. In the `default` branch, assign the narrowed variable to a `never`. If the `switch` is exhaustive, control never reaches `default`, the type of the variable there is `never` and the assignment is fine. If a case is missing, the leftover member flows into `default` and does not fit `never`.

```console
$ cat > missing.ts <<'EOF'
type Req =
  | { status: "loading" }
  | { status: "error"; error: string }
  | { status: "ok"; data: string }

function render(r: Req): string {
  switch (r.status) {
    case "loading":
      return "..."
    case "ok":
      return r.data
    default: {
      const _exhaustive: never = r
      return _exhaustive
    }
  }
}
EOF

$ tsc --noEmit missing.ts
missing.ts(13,13): error TS2322: Type '{ status: "error"; error: string; }' is not assignable to type 'never'.
```

The error state has no `case`, so after `loading` and `ok` are ruled out, `r` in `default` might still be `{ status: "error"; error: string }`. Line 13, column 13 is `_exhaustive`, and assigning that member to it is TS2322. The message names the exact state that you forgot. The compiler has turned "did I handle every case?" from a question that you have to remember to ask into one that it answers for you. [[the-top-and-bottom]] covers why `never` is the bottom type and why only `never` can be assigned to `never`.

Add the missing `case "error":` back, and the file compiles. The `state.ts` version, with all three cases plus this `default`, type-checks cleanly.

## The payoff of adding a variant

Exhaustiveness checking is worth a little ceremony because of what happens when the domain grows. Suppose that a request can now be cancelled. You add the variant to the union, and every exhaustive `switch` that does not yet handle it fails to compile, pointing at the exact spot.

```console
$ cat > addvariant.ts <<'EOF'
type Req =
  | { status: "loading" }
  | { status: "error"; error: string }
  | { status: "ok"; data: string }
  | { status: "cancelled" }

function render(r: Req): string {
  switch (r.status) {
    case "loading":
      return "..."
    case "error":
      return "! " + r.error
    case "ok":
      return r.data
    default: {
      const _exhaustive: never = r
      return _exhaustive
    }
  }
}
EOF

$ tsc --noEmit addvariant.ts
addvariant.ts(16,13): error TS2322: Type '{ status: "cancelled"; }' is not assignable to type 'never'.
```

One change to the type, and `tsc` walks you to every place that needs updating. Here the `never` line on line 16 reports `{ status: "cancelled"; }` as the member that is not handled. In a real codebase, with that union handled in a dozen switches, this is the difference between a safe refactor and a hunt for the ones that you missed. The model does not only forbid illegal states, it makes adding a legal state a guided edit.

The same discriminated union sits under the `Result` type from the lesson on functional patterns and from [[errors-and-result-types]], which is why reading a `Result` forces you to handle the failure.

```mistakes
- **Modeling states with independent booleans.** `loading`, `error` and `done` as separate flags make contradictory combinations representable. Collapse them into one discriminated union with a single `status` field, so that only the real states exist.
- **Forgetting the exhaustive `default`.** Without the `never` assignment, a missing case is either silent, in a function that returns `void`, or reported as TS2366 without naming the case. Add the `default` that assigns the narrowed value to `never`, so that the gap becomes an error that names it.
- **Using a discriminant that is not a literal.** The discriminant must be a literal type, such as `"ok"`, `1` or `true`, that differs across members. A plain `string` field cannot narrow the union, because testing it does not single out one member.
- **Reaching for a field with `!` or a cast to dodge narrowing.** `r.data!` or `(r as any).data` throws away the protection, because you are overriding the one check that proves the field is there. Narrow on the discriminant, and read the field in its member.
- **Adding a variant without running the type checker again.** The benefit of the `never` check is that it flags the switches that you forgot. Add the variant, then let `tsc` route you to every case that is not handled before you call the change done.
```

## Practice

```task
id: mwt-build-union
title: Replace flags with a discriminated union
goal: |
  Work in `~/lab/design/task-model`, in a file named `payment.ts`. A payment is modeled badly as `{ pending: boolean; approved: boolean; declinedReason?: string }`, which allows `pending` and `approved` to both be true. Replace it with a discriminated union, `type Payment`, of exactly three states, told apart by a `status` field.

  - `"pending"`, with no extra data.
  - `"approved"`, which carries an `amount: number`.
  - `"declined"`, which carries a `reason: string`.

  Then write `function describe(p: Payment): string`, with a `switch` on `status`. It returns `"waiting"` for pending, `"paid " + amount` for approved and `"no: " + reason` for declined. Log `describe` of an approved payment with `amount: 50`, then of a declined payment with `reason: "nsf"`.

  One check runs the file, and must print exactly:

  ```
  paid 50
  no: nsf
  ```

  One checks that the word `boolean` appears nowhere in the file, and prints `clean`. The last runs `tsc --noEmit payment.ts`, finds no errors, and prints `clean`.
setup: |
  mkdir -p /home/learner/lab/design/task-model
hints:
  - 'Each member is `{ status: "..."; ...its own fields }`, and the members are joined with `|`.'
  - 'Only the `approved` member has `amount`, and only the `declined` member has `reason`. The compiler stops you from reading a field in the wrong member.'
  - 'Narrow with `switch (p.status)`, and read the field of each member inside its own `case`.'
checks:
  - name: Approved and declined states render correctly
    run: 'cd /home/learner/lab/design/task-model && tsx payment.ts'
    expect: |
      paid 50
      no: nsf
  - name: The model replaced flags, no boolean fields remain
    run: 'cd /home/learner/lab/design/task-model && grep -q "boolean" payment.ts && echo found || echo clean'
    expect: clean
  - name: describe type-checks with no field-access errors
    run: 'cd /home/learner/lab/design/task-model && tsc --noEmit payment.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
solution: |
  cd ~/lab/design/task-model
  cat > payment.ts <<'EOF'
  type Payment =
    | { status: "pending" }
    | { status: "approved"; amount: number }
    | { status: "declined"; reason: string }

  function describe(p: Payment): string {
    switch (p.status) {
      case "pending":
        return "waiting"
      case "approved":
        return "paid " + p.amount
      case "declined":
        return "no: " + p.reason
    }
  }

  console.log(describe({ status: "approved", amount: 50 }))
  console.log(describe({ status: "declined", reason: "nsf" }))
  EOF
  tsx payment.ts
```

```task
id: mwt-exhaustive
title: Add a never check and let it catch a gap
goal: |
  Work in `~/lab/design/task-never`. In `shape.ts`, define `type Shape = { kind: "circle"; r: number } | { kind: "square"; side: number }`, and write `function area(s: Shape): number` with a `switch (s.kind)`.

  - `circle` returns `Math.PI * s.r * s.r`.
  - `square` returns `s.side * s.side`.
  - A `default` branch assigns `s` to `const _exhaustive: never` and returns it.

  This file must compile. Log `area({ kind: "square", side: 4 })` at the end. Then, in a second file named `broken.ts`, copy the same type and `area`, but delete the `square` case, so that `tsc` rejects it with a `never` error, TS2322, that names the square variant.

  One check type-checks `shape.ts`, runs it if it compiles, and must print exactly:

  ```
  16
  ```

  One runs `tsc --noEmit broken.ts`, looks for `error TS2322` in its output, and prints `ok`. The last checks that `broken.ts` has no `case "square"`, and prints `gap`.
setup: |
  mkdir -p /home/learner/lab/design/task-never
hints:
  - 'The `default` branch is `const _exhaustive: never = s`, then `return _exhaustive`. An exhaustive switch never reaches it, so `s` is `never` there.'
  - 'In `broken.ts`, removing the `square` case leaves `{ kind: "square"; side: number }` flowing into `default`, and it does not fit `never`.'
  - 'The broken file is supposed to fail `tsc`, because that failure is what the check looks for.'
checks:
  - name: The complete shape file compiles and computes the square area
    run: 'cd /home/learner/lab/design/task-never && tsc --noEmit shape.ts 2>&1 | grep -qE "error TS" && echo errors || tsx shape.ts'
    expect: '16'
  - name: The broken file is rejected by the never exhaustiveness check
    run: 'cd /home/learner/lab/design/task-never && tsc --noEmit broken.ts 2>&1 | grep -qF "error TS2322" && echo ok'
    expect: ok
  - name: The broken file is missing the square case
    run: 'cd /home/learner/lab/design/task-never && grep -q ''case "square"'' broken.ts && echo has || echo gap'
    expect: gap
solution: |
  cd ~/lab/design/task-never
  cat > shape.ts <<'EOF'
  type Shape = { kind: "circle"; r: number } | { kind: "square"; side: number }

  function area(s: Shape): number {
    switch (s.kind) {
      case "circle":
        return Math.PI * s.r * s.r
      case "square":
        return s.side * s.side
      default: {
        const _exhaustive: never = s
        return _exhaustive
      }
    }
  }

  console.log(area({ kind: "square", side: 4 }))
  EOF
  cat > broken.ts <<'EOF'
  type Shape = { kind: "circle"; r: number } | { kind: "square"; side: number }

  function area(s: Shape): number {
    switch (s.kind) {
      case "circle":
        return Math.PI * s.r * s.r
      default: {
        const _exhaustive: never = s
        return _exhaustive
      }
    }
  }
  EOF
  tsc --noEmit shape.ts
  tsx shape.ts
```
