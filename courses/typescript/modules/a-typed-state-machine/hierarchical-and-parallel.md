---
id: hierarchical-and-parallel
title: "Hierarchical and parallel states"
summary: "Real workflows nest. `inReview` is not atomic, because inside it a legal check and an editorial check run at the same time, and the document leaves review only when both clear. This lesson models that with a discriminated union whose `inReview` member carries its own sub-state. That sub-state is a record of two parallel regions, and each region holds its own value, `pending` or `cleared`. A single `review` function advances either region and lets `approve` through only when a predicate over both regions holds. The lesson captures a region clearing, an approval blocked because the other region is still pending and the approval succeeding once both have cleared."
minutes: 26
objectives:
  - "Model a compound state as a member of a discriminated union that carries its sub-state"
  - "Represent parallel regions as a record of independent values"
  - "Advance one region at a time while leaving the others untouched"
  - "Gate a transition out of a compound state on a predicate over all its regions"
  - "Narrow on the `kind` discriminant before reaching the nested data of a state"
sources:
  - title: "Stately: Parallel states"
    url: https://stately.ai/docs/parallel-states
  - title: "Stately: Parent (compound) states"
    url: https://stately.ai/docs/parent-states
  - title: "TypeScript Handbook: Narrowing (discriminated unions)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#discriminated-unions
resources:
  - title: "Wikipedia: UML state machine (nested and orthogonal regions)"
    url: https://en.wikipedia.org/wiki/UML_state_machine
    kind: reference
    note: "The statechart ideas that this lesson encodes in types, states nested inside states and orthogonal regions that are active at the same time."
  - title: "Stately: States"
    url: https://stately.ai/docs/states
    kind: reference
    note: "How a compound state contains child states, which is the model behind the `inReview` member carrying its own `Review` sub-state."
---

## When a state has states inside it

Up to now each state has been atomic, and `inReview` was a single name. But review is really two jobs running side by side, a legal check and an editorial check. Each one is pending or cleared on its own, both run while the document is `inReview`, and the document may be approved only once both have cleared.

That is two ideas from statecharts at once. *Hierarchy* is a state that contains a smaller machine. *Parallel regions*, also called orthogonal regions, are two sub-states that are active at the same time.

The flat union from the earlier lessons cannot express this, because the bare literal `"inReview"` has no place to hang the state of the two checks. The fix is to make the state of the document a discriminated union in which each member carries exactly the data that its state needs. The data of the `inReview` member is itself a small machine.

## Each state carries its own data

`hier.ts` holds the types, the `review` function and a driver that prints the state after each event.

```console runnable
$ mkdir -p ~/lab/state-machine

$ cd ~/lab/state-machine

$ cat > hier.ts <<'EOF'
// inReview is a compound state. It runs two parallel regions, legal and
// editorial, and each region has its own small state. The document leaves
// review only when both regions have cleared.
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

// show prints the kind of a state and the data that it carries.
const show = (d: DocState): string =>
  d.kind === "inReview" ? "inReview " + JSON.stringify(d.review)
  : d.kind === "approved" ? "approved by " + d.by
  : d.kind

let s: DocState = {
  kind: "inReview",
  review: { legal: "pending", editorial: "pending" },
}
s = review(s, { type: "clearLegal" })
console.log("clearLegal:", show(s))
s = review(s, { type: "approve", by: "ada" })
console.log("approve:", show(s))
s = review(s, { type: "clearEditorial" })
console.log("clearEditorial:", show(s))
s = review(s, { type: "approve", by: "ada" })
console.log("approve:", show(s))
EOF

$ tsx hier.ts
clearLegal: inReview {"legal":"cleared","editorial":"pending"}
approve: inReview {"legal":"cleared","editorial":"pending"}
clearEditorial: inReview {"legal":"cleared","editorial":"cleared"}
approve: approved by ada
```

The shape changed from a union of literals to a union of objects, each with a `kind` discriminant, and that is what buys the nesting.

- `{ kind: "draft" }` and `{ kind: "published" }` carry nothing, so they are atomic.
- `{ kind: "approved"; by: string }` carries who approved.
- `{ kind: "inReview"; review: Review }` carries a whole `Review`. `Review` is a record of two parallel regions, `legal` and `editorial`, and each is a `Region` that is `"pending"` or `"cleared"` on its own.

The two regions advance on their own events, and `bothCleared` is the predicate that says the compound state is done. `show` prints the kind of a state, plus the regions for `inReview` and the approver for `approved`.

## Advancing regions, and the guard out

Each line of the output is the name of the event, followed by the state after it.

- `clearLegal` clears one region. It returns a new `inReview` with `legal: "cleared"`, and the spread `{ ...state.review, legal: "cleared" }` copies `editorial` unchanged. The line shows `legal` cleared while `editorial` is still `pending`, so the regions really are independent.
- The first `approve` is blocked. It arrives while `editorial` is still `pending`, so `bothCleared` is `false`, and the function returns `state` unchanged. The line is the same as the one before it, still `inReview`. This is a guard, like the ones in the last lesson, but its condition is a predicate over the parallel regions.
- `clearEditorial` clears the other region, so both regions now read `cleared`.
- The second `approve` passes the guard and moves to `{ kind: "approved", by: "ada" }`, which `show` prints as `approved by ada`.

Two details carry the types. The early `if (state.kind !== "inReview") return state` narrows `state` to the `inReview` member for the rest of the function, which is why `state.review` is reachable, because it exists on no other member. And the clearing cases rebuild the whole result instead of changing it in place, so each transition produces a fresh `DocState` and leaves the previous one untouched. [[narrowing]] is the discriminant mechanism doing the work.

```quiz
id: hp-why-union-of-objects
question: "Why model `inReview` as `{ kind: \"inReview\"; review: Review }` in a union of objects, instead of keeping a flat union of literal states and adding a field `review?: Review` beside it?"
options:
  - text: "Carrying `review` inside the `inReview` member ties the sub-state to exactly the state that has one, because an optional field outside it would also exist on `draft`, `approved` and `published`, where it means nothing and could be read by mistake"
    correct: true
  - "A union of objects runs faster than a union of literals, because objects compare by reference"
  - "Optional fields are not allowed under strict mode, because strict mode requires every field"
  - "Literal unions cannot be used with a `switch`, because a `switch` needs objects"
explain: "A discriminated union gives each state exactly its own data. Only `inReview` has a `review`, and narrowing on `kind` makes it reachable only there. An optional `review` beside every state loses that tie and forces every other state to carry a field that it does not use."
```

```quiz
id: hp-parallel-regions
question: "The `Review` sub-state is `{ legal: Region; editorial: Region }`. Why a record of two regions instead of more states such as `inReview-legalCleared`, `inReview-editorialCleared` and `inReview-bothCleared`?"
options:
  - text: "Each parallel region varies on its own, because a record holds every combination as the product of the regions, while listing each combination as a separate state multiplies the states as regions are added"
    correct: true
  - "Names of states cannot contain hyphens, because a literal type rejects them"
  - "A record is the only shape that a `switch` can read, because a `switch` needs fields"
  - "The regions must share a single value to stay in sync, because parallel regions move together"
explain: "Two regions of two values each already make four combinations, and a third region would make eight. A record of independent regions holds the same information without that growth, and each region advances on its own event."
```

## Mistakes

```mistakes
- **Flattening a sub-state into optional fields beside the state.** `review?: Review` on a flat union puts the field on every state, though it means something on one. Put it inside the `inReview` member, so that only that state carries it and narrowing guards access to it.
- **Listing every combination of regions as its own state.** States such as `legalCleared`, `editorialCleared` and `bothCleared` multiply with each region. Model the regions as a record of independent values, and compute whether review is done with a predicate.
- **Reading `state.review` without narrowing on `kind`.** `review` exists only on the `inReview` member, so it is TS2339 until you check `state.kind === "inReview"` or return early for every other kind. Narrow first.
- **Changing one region in place.** `state.review.legal = "cleared"` changes the old state object. Rebuild it with `{ ...state.review, legal: "cleared" }`, so that each transition returns a fresh `DocState`.
- **Letting a compound state exit while a region is pending.** The transition out, `approve`, must be guarded on all the regions with `bothCleared(state.review)`, or the document leaves review with only one check done.
```

## Practice

```task
id: hp-checkout
title: A checkout with two parallel regions
goal: |
  Work in `~/lab/state-machine/task-checkout`. A checkout collects two
  things in parallel, a payment and an address, and can confirm only once
  both are done. Write `checkout.ts` with these parts.

  - `type Field = "pending" | "done"` and
    `type Regions = { payment: Field; address: Field }`.
  - `type Checkout = { kind: "collecting"; regions: Regions } | { kind: "confirmed" }`.
  - `type CheckoutEvent = { type: "payment" } | { type: "address" } | { type: "confirm" }`.
  - `function step(state: Checkout, event: CheckoutEvent): Checkout`. If the
    state is not `collecting`, it returns the state unchanged. A `payment`
    event marks `payment: "done"` and leaves the address alone. An
    `address` event marks `address: "done"` and leaves the payment alone. A
    `confirm` moves to `{ kind: "confirmed" }` only when both regions are
    `"done"`, and otherwise returns the state unchanged.

  Drive the checkout from
  `{ kind: "collecting", regions: { payment: "pending", address: "pending" } }`.
  Send `payment` and then `confirm`, and log `state.kind`. Then send
  `address` and then `confirm`, and log `state.kind` again.

  The first check runs `tsx checkout.ts` and expects `collecting` and then
  `confirmed`. The second runs `tsc --noEmit checkout.ts` and prints
  `clean` when the output has no `error TS` line. The third checks that
  `checkout.ts` contains the words `payment` and `address`.
setup: |
  mkdir -p /home/learner/lab/state-machine/task-checkout
hints:
  - 'Narrow with `if (state.kind !== "collecting") return state` before touching `state.regions`.'
  - 'Clear one region with a spread, as in `{ ...state.regions, payment: "done" }`.'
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
