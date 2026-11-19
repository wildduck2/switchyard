---
id: events-and-listeners
title: Events and listeners
summary: "`addEventListener` is typed by an event map. The string that you pass picks the event type that your callback receives, so `\"click\"` gives you a `PointerEvent`, `\"keydown\"` a `KeyboardEvent` and `\"input\"` an `InputEvent`. Each one has the properties that the event has, all without a single annotation. This lesson reads those inferred event types from the compiler and uses the properties they make available. It also explains the one real trap. `event.target` is typed `EventTarget | null`, which is wider than the element that you attached the listener to on purpose, so reaching the properties of the element needs a narrowing step."
minutes: 25
objectives:
  - "Explain how an event map maps an event name to its event type"
  - "Read the event type that a listener callback receives for `click`, `keydown` and `input`"
  - "Use properties of specific events, such as `key` and `clientX`"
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
    note: "The element that the event started from, typed `EventTarget | null`. This lesson shows why it is wider than the element that you listened on and how to narrow it."
  - title: "MDN: PointerEvent"
    url: https://developer.mozilla.org/en-US/docs/Web/API/PointerEvent
    kind: reference
    note: "What a click callback receives today. A `PointerEvent` extends `MouseEvent` and carries the coordinate and button properties."
---

## The event name picks the event type

`addEventListener` has overloads based on a map from event names to event types. You pass a string, and the parameter of the callback is typed to match, with no annotation. Try three listeners to see what each callback receives, with the same trick of assigning to a `number` that makes the compiler print the type:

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

Each error points at `probe`, at column 9 of lines 3, 6 and 10. The three listeners get three different event types, all inferred from the event name alone:

- `"click"` gives `PointerEvent`. A click today is a pointer interaction, and `PointerEvent` extends `MouseEvent`, so it still carries `clientX`, `button` and the rest, plus fields for pointers.
- `"keydown"` gives `KeyboardEvent`, with `key`, `code` and `shiftKey`.
- `"input"` gives `InputEvent`, with `data` and `inputType`.

Nobody annotated `(e) =>`. The map did it. The `!` after each query is the non-null assertion from [[type-guards-and-assertions]], used here only to keep the example short. Real code would guard against `null`.

```quiz
id: evt-infer
question: "In `btn.addEventListener(\"keydown\", (e) => { ... })`, what is the type of `e`, and where does it come from?"
options:
  - text: "`KeyboardEvent`, because an event map picks the event type of the callback from the event name"
    correct: true
  - "`Event`, because all listeners receive the base `Event`"
  - "`any`, because you did not annotate `e`"
  - "`KeyboardEvent` only if you annotate `e`, because callbacks are not inferred"
explain: "`addEventListener` has overloads that map each known event name to its event type. Passing `\"keydown\"` selects `KeyboardEvent` for the callback parameter with no annotation."
```

## Use the properties of each event type

Because the event has a precise type, its specific properties type-check with no cast. A `keydown` handler reads `e.key`, and a `click` handler reads the pointer coordinates:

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

`e.clientX` and `e.clientY` come from `MouseEvent`, which `PointerEvent` extends, and `e.key` comes from `KeyboardEvent`. With the wrong event name, these properties are gone. Reading `e.clientX` in a `keydown` callback fails with `TS2339: Property 'clientX' does not exist on type 'KeyboardEvent'.` The event map keeps the properties honest.

## currentTarget, target and the one real trap

Every event has two properties that point at an element, and they are not the same:

- `currentTarget` is the element that the listener is attached to, the one that you called `addEventListener` on.
- `target` is the element that the event started from. Events bubble up from descendants, so it may be a child deep inside.

Both are typed `EventTarget | null`, which is wider than the specific element on purpose. Check them:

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

The errors point at `a` and `b`, and both types are `EventTarget | null`, the bare base type, not `HTMLElement`. That is correct and sometimes annoying. The compiler cannot know which element the event came from, only that it was some event target or nothing. So to read the properties of the element from `e.target`, you narrow it, as the lesson on element types and casts in this module does. An `instanceof` guard both checks and types it:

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

Inside the `instanceof` guard, `e.target` is an `HTMLButtonElement`, so `textContent` type-checks, and at runtime the block runs only when the click landed on a button. Event delegation is built on this narrowing of `e.target`, and [[typed-forms-and-events]] develops it further.

```quiz
id: evt-target-type
question: "Why is `event.target` typed `EventTarget | null` rather than the element you attached the listener to?"
options:
  - text: "`target` can be any descendant that the event started on, because events bubble"
    correct: true
  - "The DOM types are wrong, because `target` should be the element"
  - "`target` is `null` until the event fires, because it is filled in late"
  - "It is the same type, because `EventTarget` is another name for `HTMLElement`"
explain: "`target` is where the event started, which may be a child far below the element of the listener, because events bubble up. The compiler cannot know its specific type, so it is `EventTarget | null`. Narrow it with `instanceof` to reach the properties of an element. `currentTarget` is the element of the listener itself, but it is typed the same way."
```

```mistakes
- **Annotating the event parameter by hand.** `(e: KeyboardEvent) =>` repeats what the event name already infers. A wider annotation loses properties, so `(e: Event) =>` makes `e.key` fail with `TS2339`, and a wrong one such as `(e: MouseEvent) =>` on `"keydown"` fails with `TS2769: No overload matches this call.` Let the map do the work.
- **Reading `e.target.value` directly.** `target` is `EventTarget | null`, so it may be `null`, which is `TS18047`, and it has no `value`, which is `TS2339`. Narrow with `if (e.target instanceof HTMLInputElement)` first.
- **Confusing `target` with `currentTarget`.** `target` is where the event started, possibly a child, and `currentTarget` is the element that you listened on. Delegation relies on the difference.
- **Assuming that `"click"` gives a plain `Event`.** It infers `PointerEvent`, which extends `MouseEvent`, so coordinate and button properties are available without a cast.
```

## Practice

```task
id: evt-key
title: Handle a key by name
goal: |
  Work in `~/lab/the-dom-types/events`. Write `keys.ts` that adds a `"keydown"` listener on `document`. Inside it, check `e.key === "Enter"`, and log `"submit"` when it is true. `e.key` is available because the event is inferred as `KeyboardEvent`.

  One check runs `tsc --noEmit keys.ts`, which must report no errors. Another looks for `e.key` in `keys.ts`.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/events
hints:
  - 'Use `document.addEventListener("keydown", (e) => { ... })` with no annotation on `e`.'
  - 'Read `e.key` and compare it to `"Enter"`.'
  - 'The event type is inferred, so `e.key` type-checks with no annotation.'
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
  Work in `~/lab/the-dom-types/events`. Write `delegate.ts` that adds a `"click"` listener on `document`. Inside it, guard `e.target` with `if (e.target instanceof HTMLButtonElement)` before you log `e.target.textContent`. The guard is what turns the wide `EventTarget | null` into a usable button.

  One check runs `tsc --noEmit delegate.ts`, which must report no errors. Another looks for `e.target instanceof HTMLButtonElement` in `delegate.ts`.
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
