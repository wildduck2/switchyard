---
id: hierarchical-and-parallel
title: "Hierarchical and parallel states"
summary: "Real workflows nest: `inReview` is not atomic — inside it, a legal check and an editorial check run at the same time, and the document leaves review only when both clear. This lesson models that with a discriminated union whose `inReview` arm carries its own sub-state, and whose sub-state is a record of two parallel regions each holding its own little `pending`/`cleared` value. A single `review` function advances either region and lets `approve` through only when a predicate over both regions holds. It captures a region clearing, an approval blocked because the other region is still pending, and the approval succeeding once both have cleared."
minutes: 26
objectives:
  - "Model a compound state as a discriminated-union arm that carries its sub-state"
  - "Represent parallel regions as a record of independent sub-state values"
  - "Advance one region at a time while leaving the others untouched"
  - "Gate a transition out of a compound state on a predicate over all its regions"
  - "Narrow on the `kind` discriminant before reaching a state's nested data"
sources:
  - title: "Stately: Parallel states"
    url: https://stately.ai/docs/parallel-states
  - title: "Stately: Parent (compound) states"
    url: https://stately.ai/docs/parent-states
  - title: "TypeScript Handbook: Narrowing — discriminated unions"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
resources:
  - title: "Wikipedia: UML state machine — nested and orthogonal regions"
    url: https://en.wikipedia.org/wiki/UML_state_machine
    kind: reference
    note: "The statechart ideas this lesson encodes in types: hierarchically nested states, and orthogonal (parallel) regions that are active at the same time."
  - title: "Stately: States"
    url: https://stately.ai/docs/states
    kind: reference
    note: "How a compound state contains child states — the conceptual model behind the `inReview` arm carrying its own `Review` sub-state."
---

## When a state has states inside it

Up to now each state has been atomic — `inReview` was a single name. But review is really two jobs running side by side: a **legal** check and an **editorial** check. Each is independently either pending or cleared, both are happening while the document is `inReview`, and the document may be approved only once *both* have cleared. That is two ideas from statecharts at once: **hierarchy** (a state that contains a smaller machine) and **parallel regions** (two sub-states active simultaneously, also called orthogonal regions).

The flat union from the earlier lessons cannot express this: there is no place on the bare literal `"inReview"` to hang the legal/editorial sub-state. The fix is to make the document's state a **discriminated union** where each arm carries exactly the data that state needs — and the `inReview` arm's data is itself a little machine.

## Each state carries its own data

```console runnable
$ mkdir -p ~/lab/state-machine

$ cd ~/lab/state-machine

$ cat > hier.ts <<'EOF'
// inReview is a COMPOUND state: it runs two parallel regions, legal and
// editorial, each with its own little state. The document leaves review only
// when both regions have cleared.
type Region = "pending" | "cleared"
type Review = { legal: Region; editorial: Region }

type DocState =
  | { kind: "draft" }
  | { kind: "inReview"; review: Review }
  | { kind: "approved"; by: string }
  | { kind: "published" }

type ReviewEvent =
  | { type: "clearLegal" }
  | { type: "clearEditorial" }
  | { type: "approve"; by: string }

const bothCleared = (r: Review): boolean =>
  r.legal === "cleared" && r.editorial === "cleared"

function review(state: DocState, event: ReviewEvent): DocState {
  if (state.kind !== "inReview") return state
  switch (event.type) {
    case "clearLegal":
      return { kind: "inReview", review: { ...state.review, legal: "cleared" } }
    case "clearEditorial":
      return { kind: "inReview", review: { ...state.review, editorial: "cleared" } }
    case "approve":
      return bothCleared(state.review)
        ? { kind: "approved", by: event.by }
        : state
  }
}

let s: DocState = {
  kind: "inReview",
  review: { legal: "pending", editorial: "pending" },
}
s = review(s, { type: "clearLegal" })
console.log(s.kind, JSON.stringify(s.kind === "inReview" ? s.review : {}))
s = review(s, { type: "approve", by: "ada" })
console.log(s.kind, "(approve too early: both regions must clear first)")
s = review(s, { type: "clearEditorial" })
s = review(s, { type: "approve", by: "ada" })
console.log(s.kind, s.kind === "approved" ? "by " + s.by : "")
EOF
```

The shape changed from a union of **literals** to a union of **objects**, each with a `kind` discriminant. That is what buys the nesting:

- `{ kind: "draft" }` and `{ kind: "published" }` carry nothing — they are atomic.
- `{ kind: "approved"; by: string }` carries who approved.
- `{ kind: "inReview"; review: Review }` carries a whole `Review`, and `Review` is a **record of two parallel regions**: `legal` and `editorial`, each a `Region` that is independently `"pending"` or `"cleared"`.

The two regions advance on their own events, and `bothCleared` is the predicate that says the compound state is done.

## Advancing regions, and the guard out

Running the driver shows the two regions moving independently and the approval gated on both:

```console
$ tsx hier.ts
inReview {"legal":"cleared","editorial":"pending"}
inReview (approve too early: both regions must clear first)
approved by ada
```

Step by step:

- **One region clears.** `clearLegal` returns a new `inReview` with `legal: "cleared"` and `editorial` untouched — the spread `{ ...state.review, legal: "cleared" }` changes one region and copies the other. The first line shows `legal` cleared while `editorial` is still `pending`: the regions are genuinely independent.
- **Approval blocked.** `approve` arrives while `editorial` is still `pending`. `bothCleared` is `false`, so the function returns `state` unchanged — still `inReview`. This is a guard, exactly like the ones in the previous lesson, but the condition is a predicate over the parallel regions.
- **Approval succeeds.** After `clearEditorial`, both regions are `cleared`, so the next `approve` passes the guard and moves to `{ kind: "approved"; by: "ada" }`. The third line reads `approved by ada`.

Two details carry the types. The early `if (state.kind !== "inReview") return state` **narrows** `state` to the `inReview` arm for the rest of the function, which is why `state.review` is reachable — it exists on no other arm. And in the `clear` cases the whole result is rebuilt rather than mutated, so each transition produces a fresh `DocState` and the previous one is untouched. `[[narrowing]]` is the discriminant mechanism doing the work.

```quiz
id: hp-why-union-of-objects
question: "Why model `inReview` as `{ kind: \"inReview\"; review: Review }` in a union of objects, rather than keeping a flat union of literal states and adding a top-level `review?: Review` field?"
options:
  - text: "Carrying `review` inside the `inReview` arm ties the sub-state to exactly the state that has one; a top-level optional field would be present (as `undefined`) on `draft`, `approved`, and `published` too, where it is meaningless and could be read by mistake"
    correct: true
  - "A union of objects runs faster than a union of literals"
  - "Optional fields are not allowed under strict mode"
  - "Literal unions cannot be used with a switch"
explain: "A discriminated union gives each state exactly its own data: only `inReview` has a `review`, and narrowing on `kind` makes it reachable only there. A flat `review?` on every state loses that tie and forces every other state to carry a field it does not use."
```

```quiz
id: hp-parallel-regions
question: "The `Review` sub-state is `{ legal: Region; editorial: Region }`. Why a record of two regions rather than more top-level states like `inReview-legalCleared`, `inReview-editorialCleared`, `inReview-bothCleared`?"
options:
  - text: "Parallel regions each vary independently, so a record holds their combined state as the product of the two; enumerating every combination as a separate state multiplies them and grows unmanageably as regions are added"
    correct: true
  - "Top-level states cannot have hyphens in their names"
  - "A record is the only shape a switch can read"
  - "The regions must share a single value to stay in sync"
explain: "Two regions of two values each already make four combinations; a third region would make eight. A record of independent regions represents the same information as a small product without the combinatorial blow-up, and each region advances on its own event."
```

## Mistakes

```mistakes
- **Flattening sub-state into optional top-level fields.** `review?: Review` on a flat union puts the field on every state, meaningful on one. Put it inside the `inReview` arm so only that state carries it, and narrowing guards access.
- **Enumerating every region combination as its own state.** `legalCleared`, `editorialCleared`, `bothCleared`… multiplies with each region. Model regions as a record of independent values and compute "done" with a predicate.
- **Reading `state.review` without narrowing `kind`.** `review` exists only on the `inReview` arm, so it is a type error until you check `state.kind === "inReview"` (or early-return otherwise). Narrow first.
- **Mutating one region in place.** `state.review.legal = "cleared"` changes the old state object. Rebuild — `{ ...state.review, legal: "cleared" }` — so each transition returns a fresh `DocState`.
- **Letting a compound state exit while a region is pending.** The transition out (`approve`) must be guarded on all regions — `bothCleared(state.review)` — or the document leaves review half-checked.
```

## Practice

```task
id: hp-checkout
title: A checkout with two parallel regions
goal: |
  Work in `~/lab/state-machine/task-checkout`. A checkout collects two things
  in parallel — payment and address — and can only confirm once both are done.
  In `checkout.ts`:

  - `type Field = "pending" | "done"` and
    `type Regions = { payment: Field; address: Field }`.
  - `type Checkout = { kind: "collecting"; regions: Regions } | { kind: "confirmed" }`.
  - `type CheckoutEvent = { type: "payment" } | { type: "address" } | { type: "confirm" }`.
  - `function step(state: Checkout, event: CheckoutEvent): Checkout`: if the
    state is not `collecting`, return it unchanged. A `payment` event marks
    `payment: "done"` (address untouched); an `address` event marks
    `address: "done"` (payment untouched); a `confirm` moves to
    `{ kind: "confirmed" }` only when **both** regions are `"done"`, otherwise
    it returns the state unchanged.

  Drive from `{ kind: "collecting", regions: { payment: "pending", address: "pending" } }`:
  do `payment`, then `confirm` and log `state.kind`; then `address`, then
  `confirm` and log `state.kind`.
setup: |
  mkdir -p /home/learner/lab/state-machine/task-checkout
hints:
  - 'Narrow with `if (state.kind !== "collecting") return state` before touching `state.regions`.'
  - 'Clear one region with a spread: `{ ...state.regions, payment: "done" }`.'
  - 'A helper `const ready = (r: Regions) => r.payment === "done" && r.address === "done"` gates `confirm`.'
checks:
  - name: Confirm is blocked until both regions are done
    run: 'cd /home/learner/lab/state-machine/task-checkout && tsx checkout.ts'
    expect: |
      collecting
      confirmed
  - name: It type-checks cleanly under strict
    run: 'cd /home/learner/lab/state-machine/task-checkout && tsc --noEmit checkout.ts 2>&1 | grep -qE "error TS" && echo errors || echo clean'
    expect: clean
  - name: The checkout tracks two independent regions
    run: 'cd /home/learner/lab/state-machine/task-checkout && grep -q "payment" checkout.ts && grep -q "address" checkout.ts && echo ok'
    expect: ok
solution: |
  mkdir -p ~/lab/state-machine/task-checkout
  cd ~/lab/state-machine/task-checkout
  cat > checkout.ts <<'EOF'
  type Field = "pending" | "done"
  type Regions = { payment: Field; address: Field }

  type Checkout =
    | { kind: "collecting"; regions: Regions }
    | { kind: "confirmed" }

  type CheckoutEvent =
    | { type: "payment" }
    | { type: "address" }
    | { type: "confirm" }

  const ready = (r: Regions): boolean =>
    r.payment === "done" && r.address === "done"

  function step(state: Checkout, event: CheckoutEvent): Checkout {
    if (state.kind !== "collecting") return state
    switch (event.type) {
      case "payment":
        return { kind: "collecting", regions: { ...state.regions, payment: "done" } }
      case "address":
        return { kind: "collecting", regions: { ...state.regions, address: "done" } }
      case "confirm":
        return ready(state.regions) ? { kind: "confirmed" } : state
    }
  }

  let s: Checkout = {
    kind: "collecting",
    regions: { payment: "pending", address: "pending" },
  }
  s = step(s, { type: "payment" })
  s = step(s, { type: "confirm" })
  console.log(s.kind)
  s = step(s, { type: "address" })
  s = step(s, { type: "confirm" })
  console.log(s.kind)
  EOF
  tsx checkout.ts
```
