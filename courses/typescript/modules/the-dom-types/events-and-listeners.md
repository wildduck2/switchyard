---
id: events-and-listeners
title: Events and listeners
summary: "`addEventListener` is typed by an event map: the string you pass picks the event type your callback receives, so `\"click\"` hands you a `PointerEvent`, `\"keydown\"` a `KeyboardEvent`, `\"input\"` an `InputEvent` — each with the properties that event actually has, and all without a single annotation. This lesson reads those inferred event types from the compiler, uses the properties they unlock, and untangles the one real trap: `event.target` is typed `EventTarget | null`, deliberately wider than the element you attached the listener to, so reaching the element's own properties needs a narrowing step."
minutes: 25
objectives:
  - "Explain how an event map maps an event name to its event type"
  - "Read the event type a listener callback receives for `click`, `keydown` and `input`"
  - "Use event-specific properties like `key` and `clientX`"
  - "Distinguish `event.currentTarget` from `event.target` and their `EventTarget | null` type"
  - "Narrow `event.target` to the element you need"
sources:
  - title: "MDN: EventTarget.addEventListener"
    url: https://developer.mozilla.org/en-US/docs/Web/API/EventTarget/addEventListener
  - title: "MDN: Event"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Event
  - title: "MDN: KeyboardEvent"
    url: https://developer.mozilla.org/en-US/docs/Web/API/KeyboardEvent
resources:
  - title: "MDN: Event.target"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Event/target
    kind: docs
    note: "The element that fired the event, typed EventTarget | null. This lesson shows why it is wider than the element you listened on and how to narrow it."
  - title: "MDN: PointerEvent"
    url: https://developer.mozilla.org/en-US/docs/Web/API/PointerEvent
    kind: reference
    note: "What a modern click callback receives — a PointerEvent, which extends MouseEvent and carries the coordinate and button properties."
---

## The event name picks the event type

`addEventListener` is overloaded against a map from event names to event types. You pass a string, and the callback's parameter is typed to match — no annotation needed. Probe three listeners to see what each callback receives, using the same assign-to-`number` trick that makes the compiler print the type:

```console runnable
$ mkdir -p ~/lab/the-dom-types/events

$ cd ~/lab/the-dom-types/events

$ cat > reveal.ts <<'EOF'
const btn = document.querySelector("button")!
btn.addEventListener("click", (e) => {
  const probe: number = e
})
document.addEventListener("keydown", (e) => {
  const probe: number = e
})
const input = document.querySelector("input")!
input.addEventListener("input", (e) => {
  const probe: number = e
})
EOF

$ tsc --noEmit reveal.ts
reveal.ts(3,9): error TS2322: Type 'PointerEvent' is not assignable to type 'number'.
reveal.ts(6,9): error TS2322: Type 'KeyboardEvent' is not assignable to type 'number'.
reveal.ts(10,9): error TS2322: Type 'InputEvent' is not assignable to type 'number'.
```

Three listeners, three different event types, all inferred from the event name alone:

- `"click"` → `PointerEvent`. A modern click is a pointer interaction; `PointerEvent` extends `MouseEvent`, so it still carries `clientX`, `button` and the rest, plus pointer-specific fields.
- `"keydown"` → `KeyboardEvent`, with `key`, `code`, `shiftKey`.
- `"input"` → `InputEvent`, with `data` and `inputType`.

The `(e) =>` was never annotated. The map did it. (The `!` after each query is the non-null assertion from [[type-guards-and-assertions]], used here only to keep the probe short — real code would guard the `null`.)

```quiz
id: evt-infer
question: "In `btn.addEventListener(\"keydown\", (e) => { ... })`, what is the type of `e`, and where does it come from?"
options:
  - text: "`KeyboardEvent` — `addEventListener` is typed by an event map that keys the callback's event type on the event name"
    correct: true
  - "`Event` — all listeners receive the base `Event`"
  - "`any` — you did not annotate `e`"
  - "`KeyboardEvent`, but only if you annotate `e` yourself"
explain: "`addEventListener` has overloads mapping each known event name to its event type. Passing `\"keydown\"` selects `KeyboardEvent` for the callback parameter automatically — no annotation required."
```

## Use what the event type unlocks

Because the event is typed precisely, its specific properties type-check with no cast. A `keydown` handler reads `e.key`; a `click` handler reads the pointer coordinates:

```console runnable
$ cat > handlers.ts <<'EOF'
const btn = document.querySelector("button")
if (btn) {
  btn.addEventListener("click", (e) => {
    console.log(e.clientX, e.clientY)
  })
}
document.addEventListener("keydown", (e) => {
  if (e.key === "Escape") {
    console.log("escape pressed")
  }
})
EOF

$ tsc --noEmit handlers.ts

$ echo "exit $?"
exit 0
```

`e.clientX` and `e.clientY` come from `MouseEvent` (which `PointerEvent` extends); `e.key` comes from `KeyboardEvent`. Pass the wrong event name and these would vanish — a `keydown` callback has no `clientX`, and the compiler would say so. The event map keeps the properties honest.

## currentTarget, target, and the one real trap

Two properties on every event name the element involved, and they are not the same:

- `currentTarget` is the element the listener is *attached to* — the one you called `addEventListener` on.
- `target` is the element the event *originated from* — which, because events bubble up from descendants, may be a child deep inside.

Both are typed `EventTarget | null`, deliberately wider than the specific element. Probe them:

```console runnable
$ cat > targets.ts <<'EOF'
document.addEventListener("click", (e) => {
  const a: number = e.target
  const b: number = e.currentTarget
})
EOF

$ tsc --noEmit targets.ts
targets.ts(2,9): error TS2322: Type 'EventTarget | null' is not assignable to type 'number'.
  Type 'null' is not assignable to type 'number'.
targets.ts(3,9): error TS2322: Type 'EventTarget | null' is not assignable to type 'number'.
  Type 'null' is not assignable to type 'number'.
```

Both are `EventTarget | null` — the bare base type, not `HTMLElement`. That is correct and sometimes annoying: the compiler cannot know *which* element the event came from, only that it was some event target or nothing. So to read an element's own properties off `e.target`, you narrow it, exactly as this module's lesson on element casts does — an `instanceof` guard both checks and types it:

```console runnable
$ cat > narrow-target.ts <<'EOF'
document.addEventListener("click", (e) => {
  if (e.target instanceof HTMLButtonElement) {
    console.log("clicked button:", e.target.textContent)
  }
})
EOF

$ tsc --noEmit narrow-target.ts

$ echo "exit $?"
exit 0
```

Inside the `instanceof` guard, `e.target` is an `HTMLButtonElement`, so `textContent` type-checks — and at runtime the block runs only when the click really landed on a button. This narrowing of `e.target` is the backbone of event delegation, which [[typed-forms-and-events]] builds out.

```quiz
id: evt-target-type
question: "Why is `event.target` typed `EventTarget | null` rather than the element you attached the listener to?"
options:
  - text: "Events bubble, so `target` can be any descendant the event started on — the compiler only knows it is some event target, or null"
    correct: true
  - "It is a bug in the DOM types"
  - "`target` is always `null` until the event fires"
  - "`EventTarget` is a synonym for `HTMLElement`"
explain: "`target` is where the event originated, which may be a child far below the listener's element because events bubble up. The compiler cannot know its specific type, so it is `EventTarget | null`. Narrow it with `instanceof` to reach element properties. (`currentTarget` is the listener's own element, but is typed the same way.)"
```

```mistakes
- **Annotating the event parameter by hand.** `(e: KeyboardEvent) =>` is redundant when the event name already infers it, and a mismatched annotation can even widen the type. Let the map do the work.
- **Reading `e.target.value` directly.** `target` is `EventTarget | null`; it has no `value`. Narrow with `if (e.target instanceof HTMLInputElement)` first.
- **Confusing `target` with `currentTarget`.** `target` is where the event started (possibly a child); `currentTarget` is the element you listened on. Delegation relies on the difference.
- **Assuming `\"click\"` gives a plain `Event`.** It infers `PointerEvent` (which extends `MouseEvent`), so coordinate and button properties are available without a cast.
```

## Practice

```task
id: evt-key
title: Handle a key by name
goal: |
  Work in `~/lab/the-dom-types/events`. Write `keys.ts` that adds a `"keydown"` listener on `document` and, inside it, checks `e.key === "Enter"` and logs `"submit"` when true. Confirm it type-checks under `tsc --noEmit` — `e.key` is available because the event is inferred as `KeyboardEvent`.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/events
hints:
  - 'Use `document.addEventListener("keydown", (e) => { ... })` with no annotation on `e`.'
  - 'Read `e.key` and compare it to `"Enter"`.'
  - 'The event type is inferred, so `e.key` just works.'
checks:
  - name: The keydown handler type-checks
    run: cd /home/learner/lab/the-dom-types/events && tsc --noEmit keys.ts && echo clean
    expect: clean
  - name: It reads e.key
    run: cd /home/learner/lab/the-dom-types/events && grep -q 'e.key' keys.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/events
  cat > keys.ts <<'EOF'
  document.addEventListener("keydown", (e) => {
    if (e.key === "Enter") {
      console.log("submit")
    }
  })
  EOF
  tsc --noEmit keys.ts && echo clean
```

```task
id: evt-delegate
title: Narrow the event target
goal: |
  Still in `~/lab/the-dom-types/events`, write `delegate.ts` that adds a `"click"` listener on `document` and, inside it, guards `e.target` with `if (e.target instanceof HTMLButtonElement)` before logging `e.target.textContent`. Confirm it type-checks — the guard is what turns the wide `EventTarget | null` into a usable button.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/events
hints:
  - 'The listener parameter `e` needs no annotation.'
  - 'Guard with `if (e.target instanceof HTMLButtonElement) { ... }`.'
  - 'Inside the guard, `e.target.textContent` type-checks.'
checks:
  - name: The delegated handler type-checks
    run: cd /home/learner/lab/the-dom-types/events && tsc --noEmit delegate.ts && echo clean
    expect: clean
  - name: It narrows the target with instanceof
    run: cd /home/learner/lab/the-dom-types/events && grep -q 'e.target instanceof HTMLButtonElement' delegate.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/events
  cat > delegate.ts <<'EOF'
  document.addEventListener("click", (e) => {
    if (e.target instanceof HTMLButtonElement) {
      console.log(e.target.textContent)
    }
  })
  EOF
  tsc --noEmit delegate.ts && echo clean
```
