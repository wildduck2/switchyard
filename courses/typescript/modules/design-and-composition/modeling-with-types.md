---
id: modeling-with-types
title: "Modeling with types"
summary: "The strongest thing a type system can do for a design is refuse to represent a state that should never exist — a request that is loading and errored and done all at once, a value whose two fields contradict each other. This lesson takes a flag-soup model that lets those contradictions compile, replaces it with a discriminated union where each state carries exactly its own data, narrows it with an exhaustive `switch`, and wires a `never` check that turns every forgotten case into a compile error — including the moment you add a new variant, captured live from `tsc`."
minutes: 28
objectives:
  - "Spot a model where illegal states are representable, and why that invites bugs"
  - "Replace flags with a discriminated union so each state carries exactly its own fields"
  - "Narrow a union by its discriminant and access a field only in the arm that has it"
  - "Add an exhaustiveness check with `never` so a missing case fails to compile"
  - "See the `never` check flag a forgotten case automatically when a new variant is added"
sources:
  - title: "TypeScript Handbook: Narrowing — discriminated unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
  - title: "TypeScript Handbook: Narrowing — exhaustiveness checking with never"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
  - title: "TypeScript Handbook: Everyday Types — union types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
resources:
  - title: "TypeScript Handbook: Unions and Intersection Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#intersection-types
    kind: reference
    note: "The full reference for building composite object types, the raw material a discriminated union is assembled from."
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#never
    kind: reference
    note: "What `never` means and where it comes from — the type with no values, which is exactly what an exhaustive switch should have left over."
---

## Make illegal states unrepresentable

Most of the bugs that survive a type checker are not type errors — they are *impossible states that the types allowed anyway*. A design goal that pays for itself over and over is to shape your types so the bad states cannot even be written down. If a value cannot be constructed, no code has to defend against it, no test has to cover it, and no reviewer has to notice it was missing.

The classic example is modelling an asynchronous request with separate flags. It looks reasonable:

```console runnable
$ mkdir -p ~/lab/design/model

$ cd ~/lab/design/model

$ cat > flags.ts <<'EOF'
type Req = { loading: boolean; error?: string; data?: string }
const bad: Req = { loading: true, error: "boom", data: "hi" }
console.log(bad.data!.toUpperCase())
EOF
```

```console
$ tsc --noEmit flags.ts
```

`tsc` printed nothing: the file compiles cleanly. That is the problem. The value `bad` says the request is **loading**, **and** has an **error**, **and** has **data** — three things that can never be true together — and the type `Req` is perfectly happy with it. The model allows `2 × 2 × 2 = 8` combinations of its fields, but the domain has only three real states: loading, errored, succeeded. The other five are nonsense the type invited in. Every function that reads a `Req` now has to decide what to do when `loading` is true *and* `error` is set, because the type says that can happen — and that `bad.data!` with its non-null assertion is the kind of lie such a model forces you to tell.

## One shape per state

A **discriminated union** fixes this by giving each state its own object type, each carrying exactly the data that state has, all sharing one common literal field — the **discriminant** — that says which state it is:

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

Now count the states: exactly three, and each one carries only what belongs to it. The loading state has no `error` and no `data` — those fields do not exist on it, so you cannot set them and cannot read them. The error state has an `error` and *only* an `error`. The contradiction from the flag model is now unwriteable: there is no shape in this union with both `error` and `data`, so `{ status: "loading", error: "boom", data: "hi" }` is not a `Req` at all. The type's set of possible values finally matches the domain's. `[[unions-and-literals]]` covers how literal types like `"loading"` build these unions.

## Narrowing to the right arm

The `switch` above is not just control flow — each `case` is a **narrowing**. Inside `case "ok":`, TypeScript knows `r` is the `{ status: "ok"; data: string }` arm, so `r.data` is available and typed `string`. Inside `case "loading":` it knows there is no `data`, so reaching for it would be an error. The discriminant field is what makes this work: because `status` is a different literal in every arm, testing it tells the compiler exactly which shape you have.

That is also why you cannot read a field before you have narrowed to an arm that has it:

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

**TS2339**: `data` does not exist on `Req`, because it does not exist on *every* member — the loading arm has no `data`. The compiler will only let you touch `data` after you have proven, by checking `status`, that you are in the `ok` arm. That rejection is the model protecting you: the one place `data` might be absent is the one place the type stops you from assuming it is there. `[[narrowing]]` and `[[type-guards-and-assertions]]` go deeper on the ways a union narrows.

```quiz
id: mwt-discriminant
question: "In the union `{ status: \"loading\" } | { status: \"ok\"; data: string }`, why can't you read `r.data` without first checking `r.status`?"
options:
  - text: "`data` exists on only one arm, so on the bare union it might be absent; narrowing on the discriminant `status` proves which arm you have"
    correct: true
  - "`data` is private until the object is fully constructed"
  - "`status` must be read before any other property for syntactic reasons"
  - "The union erases all fields except the discriminant at compile time"
explain: "A property is only accessible on a union if it is present on every member. `data` is on the `ok` arm but not the `loading` arm, so it is unreachable on the bare union. Testing `status` narrows `r` to a single arm, and then the fields of that arm become available."
```

## Exhaustiveness with `never`

The three-case `switch` in `state.ts` happened to cover every state, but nothing forced it to. Leave a case out and the function quietly returns `undefined` for that state — a bug the type checker did not mention. The fix uses `never`, the type with no values. Assign the narrowed variable to a `never` in the `default` branch: if the switch is exhaustive, control never reaches `default` and the variable's type there is `never`, so the assignment is fine; if a case is missing, the leftover variant flows into `default` and will not fit `never`:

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

The error case has no `case`, so after `loading` and `ok` are ruled out, `r` in `default` still might be `{ status: "error"; error: string }`. Assigning that to `const _exhaustive: never` is **TS2322**, and the message *names the exact state you forgot*: `{ status: "error"; error: string }`. The compiler has turned "did I handle every case?" from a question you have to remember to ask into one it answers for you. `[[the-top-and-bottom]]` covers why `never` is the bottom type and why only `never` is assignable to `never`.

Add the missing `case "error":` back and the file compiles — the earlier `state.ts` with all three cases plus this `default` type-checks cleanly.

## The payoff: adding a variant

Exhaustiveness checking is worth a little ceremony because of what happens when the domain grows. Suppose a request can now be **cancelled**. You add the variant to the union — and every exhaustive switch that does not yet handle it fails to compile, pointing at the exact spot:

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

One change to the type, and `tsc` walks you to every place that needs updating — here the `never` line reports `{ status: "cancelled" }` as the unhandled variant. In a real codebase with that union handled in a dozen switches, this is the difference between a safe refactor and a hunt for the ones you missed. The model does not just forbid illegal states; it makes *adding* a legal state a guided edit. This is the same discriminated-union machinery under the `Result` type from `[[functional-patterns]]` and `[[errors-and-result-types]]`, which is why reading a `Result` forces you to handle the failure arm.

## Mistakes

```mistakes
- **Modelling states with independent booleans.** `loading`, `error` and `done` as separate flags makes contradictory combinations representable. Collapse them into one discriminated union with a single `status` field, so only the real states exist.
- **Forgetting the exhaustiveness `default`.** Without the `never` assignment, a missing case is silent — the function returns `undefined` for that state. Add the `default` that assigns the narrowed value to `never` so the gap becomes a compile error.
- **Using a non-literal discriminant.** The discriminant must be a literal type (`"ok"`, `1`, `true`) that differs across arms. A plain `string` field cannot narrow the union, because testing it does not single out one arm.
- **Reaching for a field with `!` or a cast to dodge narrowing.** `r.data!` or `(r as any).data` throws away the protection — you are overriding the one check that proves the field is there. Narrow on the discriminant and read the field in its arm.
- **Adding a variant without re-running the type checker.** The whole benefit of the `never` check is that it flags the switches you forgot. Add the variant, then let `tsc` route you to every unhandled case before you call the change done.
```

## Practice

```task
id: mwt-build-union
title: Replace flags with a discriminated union
goal: |
  Work in `~/lab/design/task-model`. A payment is modelled badly as `{ pending: boolean; approved: boolean; declinedReason?: string }`, which allows `pending` and `approved` to both be true. Replace it with a discriminated union `type Payment` of exactly three states, discriminated by a `status` field: `"pending"` (no extra data), `"approved"` (carries an `amount: number`), and `"declined"` (carries a `reason: string`). Then write `function describe(p: Payment): string` that returns `"waiting"` for pending, `"paid " + amount` for approved, and `"no: " + reason` for declined — using a `switch` on `status`.

  Put it in `payment.ts`. Logging `describe` of an approved `amount: 50` must print `paid 50`, and of a declined `reason: "nsf"` must print `no: nsf`.
setup: |
  mkdir -p /home/learner/lab/design/task-model
hints:
  - 'Each arm is `{ status: "..."; ...its own fields }`, joined with `|`.'
  - 'Only the `approved` arm has `amount`; only the `declined` arm has `reason`. The compiler will stop you reading a field in the wrong arm.'
  - 'Narrow with `switch (p.status)` and read each arm''s field inside its own `case`.'
checks:
  - name: Approved and declined states render correctly
    run: 'cd /home/learner/lab/design/task-model && tsx payment.ts'
    expect: |
      paid 50
      no: nsf
  - name: The model replaced flags — no boolean fields remain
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
  Work in `~/lab/design/task-never`. Define `type Shape = { kind: "circle"; r: number } | { kind: "square"; side: number }`. Write `function area(s: Shape): number` with a `switch (s.kind)` that handles `circle` (returns `Math.PI * s.r * s.r`) and `square` (returns `s.side * s.side`), and a `default` branch that assigns `s` to `const _exhaustive: never` and returns it. This must compile. Then, in a second file `broken.ts`, copy the same `area` but DELETE the `square` case, and confirm `tsc` rejects it with a `never` error (TS2322) that names the square variant.

  `shape.ts` must compile clean and, when it logs `area({ kind: "square", side: 4 })`, print `16`.
setup: |
  mkdir -p /home/learner/lab/design/task-never
hints:
  - 'The `default` branch is `const _exhaustive: never = s; return _exhaustive` — exhaustive switches never reach it, so `s` is `never` there.'
  - 'For `broken.ts`, removing the `square` case leaves `{ kind: "square"; side: number }` flowing into `default`, which will not fit `never`.'
  - 'The broken file is SUPPOSED to fail `tsc` — that failure is the thing the check looks for.'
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
