---
id: typed-handlers
title: Typed handlers
summary: "The DOM lib does something quietly clever: it maps each event name to the exact event type that name produces, so a `\"keydown\"` handler receives a `KeyboardEvent` and a `\"submit\"` handler a `SubmitEvent`, with no annotation from you. This lesson reads that mapping off the compiler, shows how to annotate a handler's parameter explicitly when you want to, and turns the wide `event.target` from the last lesson into a real element with an `instanceof` narrowing — the move you reach for in almost every handler you write."
minutes: 25
objectives:
  - "Rely on the event-name-to-type mapping that types a handler's parameter"
  - "Name the specific event type each common event produces"
  - "Annotate a handler parameter explicitly, and know why a wider annotation still fits"
  - "Narrow `event.target` to a concrete element with `instanceof`"
  - "Read element-specific properties only after narrowing"
sources:
  - title: "TypeScript Handbook: DOM Manipulation"
    url: https://www.typescriptlang.org/docs/handbook/dom-manipulation.html
  - title: "MDN: EventTarget.addEventListener()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/EventTarget/addEventListener
  - title: "TypeScript Handbook: Narrowing with instanceof"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#instanceof-narrowing
resources:
  - title: "MDN: KeyboardEvent"
    url: https://developer.mozilla.org/en-US/docs/Web/API/KeyboardEvent
    kind: reference
    note: "The event a `keydown` or `keyup` handler receives, with the `key` and `code` properties this lesson reads after the compiler infers the type."
  - title: "MDN: MouseEvent"
    url: https://developer.mozilla.org/en-US/docs/Web/API/MouseEvent
    kind: reference
    note: "The base type a `click` handler's `PointerEvent` extends, carrying `clientX`, `clientY` and the button properties — why a `MouseEvent` annotation still fits a click handler."
---

## The event map

In the last lesson a `click` handler's parameter was typed without any annotation from you. That is not a trick special to `click`. The DOM lib carries an interface — `HTMLElementEventMap` — that maps every event name to the exact event type it produces, and `addEventListener` is overloaded to look the name up in that map. So the type you get depends on the string you pass. Read it straight off the compiler by assigning the parameter to a type it is not, and letting the error name it:

```console runnable
$ mkdir -p ~/lab/typed-forms-and-events/handlers

$ cd ~/lab/typed-forms-and-events/handlers

$ cat > eventmap.ts <<'EOF'
const input = document.querySelector("input")!

input.addEventListener("keydown", (keyEvent) => {
  const show: string = keyEvent
})

input.addEventListener("input", (inputEvent) => {
  const show: string = inputEvent
})

input.addEventListener("change", (changeEvent) => {
  const show: string = changeEvent
})

const form = document.querySelector("form")!
form.addEventListener("submit", (submitEvent) => {
  const show: string = submitEvent
})
EOF

$ tsc --noEmit eventmap.ts
eventmap.ts(4,9): error TS2322: Type 'KeyboardEvent' is not assignable to type 'string'.
eventmap.ts(8,9): error TS2322: Type 'InputEvent' is not assignable to type 'string'.
eventmap.ts(12,9): error TS2322: Type 'Event' is not assignable to type 'string'.
eventmap.ts(17,9): error TS2322: Type 'SubmitEvent' is not assignable to type 'string'.
```

Each error names the type the compiler inferred for that handler — and they are all different. `keydown` gives a `KeyboardEvent`, `input` an `InputEvent`, `submit` a `SubmitEvent`. `change` gives a plain `Event`, because a change carries no information beyond "it changed." (Assigning each to `string` is only the device that makes the compiler print the type; delete those lines and the handlers type-check.) One more, the most common of all:

```console runnable
$ cat > clicktype.ts <<'EOF'
const b = document.querySelector("button")!
b.addEventListener("click", (clickEvent) => {
  const reveal: string = clickEvent
})
EOF

$ tsc --noEmit clicktype.ts
clicktype.ts(3,9): error TS2322: Type 'PointerEvent' is not assignable to type 'string'.
```

A `click` is a `PointerEvent` — not a `MouseEvent`, as you might expect from older material. Modern browsers deliver clicks as pointer events, and the DOM lib followed. `PointerEvent` *extends* `MouseEvent`, so everything a mouse event offers (`clientX`, `button`) is there too, plus pointer details like `pressure`. Here is the mapping worth memorizing:

| Event name | Handler parameter type | What it adds over `Event` |
|------------|------------------------|---------------------------|
| `"click"`, `"pointermove"` | `PointerEvent` | `clientX`, `clientY`, `button`, `pressure` |
| `"keydown"`, `"keyup"` | `KeyboardEvent` | `key`, `code`, `altKey`, `ctrlKey` |
| `"input"` | `InputEvent` | `data`, `inputType` |
| `"submit"` | `SubmitEvent` | `submitter` |
| `"change"`, `"focus"`, `"blur"` | `Event` | nothing — the name is all the information |

```quiz
id: th-click-type
question: "What type is the parameter of a `click` handler added with `addEventListener`?"
options:
  - text: "`PointerEvent` — which extends `MouseEvent`, so mouse properties are available too"
    correct: true
  - "`MouseEvent`, always and exactly"
  - "`Event`, the base type"
  - "`ClickEvent`"
explain: "The DOM lib maps `\"click\"` to `PointerEvent`. Because `PointerEvent` extends `MouseEvent`, properties like `clientX` are still available — but the inferred type is `PointerEvent`, not `MouseEvent`."
```

## Annotating the parameter

You can let the mapping infer the type — the usual choice — or annotate the parameter yourself. When you annotate, the type you write has to be *assignable from* the event the map produces. A wider type works, because a handler that accepts a `MouseEvent` can certainly handle the `PointerEvent` it is given (a `PointerEvent` is a `MouseEvent`):

```console runnable
$ cat > handlers.ts <<'EOF'
const b = document.querySelector("button")!
b.addEventListener("click", (mouseEvent: MouseEvent) => {
  console.log(mouseEvent.clientX)
})

const field = document.querySelector("input")!
field.addEventListener("input", (inputEvent) => {
  const target = inputEvent.target as HTMLInputElement
  console.log(target.value)
})
EOF

$ tsc --noEmit handlers.ts

$ echo "exit $?"
exit 0
```

Both type-check. The `click` handler annotates its parameter `MouseEvent` and reads `clientX` — fine, because the real `PointerEvent` has it. Annotating too *narrowly* would be rejected: a handler that demands a `KeyboardEvent` cannot be attached to `"click"`. The rule follows from how functions relate — a handler is more flexible when it asks for less — but in practice you rarely annotate at all; the inference is already exact.

## Narrowing the target to an element

The second handler above also shows the move you will make constantly: turning `event.target` into a real element. The last lesson showed that `target` is `EventTarget | null` and carries no element properties. The clean way to reach an element is `instanceof`, which both checks at runtime and narrows the type:

```console runnable
$ cat > narrowtarget.ts <<'EOF'
const form = document.querySelector("form")!
form.addEventListener("input", (inputEvent) => {
  const field = inputEvent.target
  if (field instanceof HTMLInputElement) {
    console.log(field.value)
  }
}
)
EOF

$ tsc --noEmit narrowtarget.ts

$ echo "exit $?"
exit 0
```

Inside the `if`, `field` is no longer `EventTarget | null` — the compiler narrows it to `HTMLInputElement`, and `.value` is available with full typing. `instanceof HTMLInputElement` is a genuine runtime test (is this element an `<input>`?) that doubles as a type guard, so there is no cast and no lie: if the element really is an input, you get its `value`; if it is not, the branch is skipped. This is the same narrowing machinery from [[narrowing]] and [[type-guards-and-assertions]], pointed at the DOM. Casting with `as HTMLInputElement`, as the earlier `handlers.ts` did, is shorter but unchecked — reach for `instanceof` whenever the element's identity is not already certain.

```quiz
id: th-narrow-target
question: "What is the safe way to read `.value` off `event.target` in an input handler?"
options:
  - text: "Narrow it with `if (event.target instanceof HTMLInputElement)`, then read `.value` inside the branch"
    correct: true
  - "Read `event.target.value` directly — the DOM lib allows it"
  - "Annotate the handler parameter as `HTMLInputElement`"
  - "There is no way; `target` never has a value"
explain: "`event.target` is `EventTarget | null`. `instanceof HTMLInputElement` is a runtime check that also narrows the type, so inside the branch `.value` is available with no cast. A direct read is rejected, and you cannot annotate the handler parameter as an element — it is the event, not the element."
```

```mistakes
- **Expecting a `click` to be a `MouseEvent`.** The inferred type is `PointerEvent`. It extends `MouseEvent`, so the mouse properties are there, but code or quizzes that assert `MouseEvent` exactly are wrong.
- **Annotating a handler parameter too narrowly.** Writing `(e: KeyboardEvent)` on a `"click"` listener is rejected. If you annotate at all, use the event's own type or a wider one.
- **Casting `event.target` with `as` when you are not sure.** `as HTMLInputElement` silences the compiler without checking. If the target might be something else, `instanceof` checks and narrows honestly.
- **Reaching for `event.target` when you mean the attached element.** `target` is where the event started. For the element the listener is on, use `currentTarget` (narrowed) or `this` in a non-arrow handler.
```

## Practice

```task
id: th-keyboard-key
title: Read a key off a typed keydown handler
goal: |
  Work in `~/lab/typed-forms-and-events/handlers`. Write `keys.ts` that selects an `<input>` and attaches a `keydown` listener. Inside, log `event.key` — a property of `KeyboardEvent` that the compiler knows is there because the event name typed the parameter. No annotation, no cast.

  The file must type-check: run `tsc --noEmit keys.ts` and confirm it is clean.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/handlers
hints:
  - 'Select with `document.querySelector("input")!`.'
  - 'A `keydown` handler parameter is a `KeyboardEvent`, which has `key: string`.'
  - 'Do not annotate the parameter — let the event name infer it.'
checks:
  - name: The keydown handler type-checks and reads key
    run: cd /home/learner/lab/typed-forms-and-events/handlers && tsc --noEmit keys.ts && grep -q '\.key' keys.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typed-forms-and-events/handlers
  cat > keys.ts <<'EOF'
  const field = document.querySelector("input")!
  field.addEventListener("keydown", (keyEvent) => {
    console.log("pressed", keyEvent.key)
  })
  EOF
  tsc --noEmit keys.ts && echo ok
```

```task
id: th-instanceof-value
title: Narrow a target and read its value
goal: |
  Still in `~/lab/typed-forms-and-events/handlers`, write `read.ts` that attaches an `input` listener to a selected `<form>`, narrows `event.target` with `instanceof HTMLInputElement`, and inside the narrowed branch logs `.value`. The file must type-check with no cast — the narrowing alone must make `.value` available.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/handlers
hints:
  - 'Store `event.target` in a `const`, then `if (field instanceof HTMLInputElement)`.'
  - 'Inside the branch, `field.value` is typed `string`.'
  - 'Use no `as` cast — the check below rejects one.'
checks:
  - name: It type-checks, narrows with instanceof, and avoids a cast
    run: 'cd /home/learner/lab/typed-forms-and-events/handlers && tsc --noEmit read.ts && grep -q "instanceof HTMLInputElement" read.ts && ! grep -q "as HTMLInputElement" read.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/typed-forms-and-events/handlers
  cat > read.ts <<'EOF'
  const form = document.querySelector("form")!
  form.addEventListener("input", (inputEvent) => {
    const field = inputEvent.target
    if (field instanceof HTMLInputElement) {
      console.log(field.value)
    }
  })
  EOF
  tsc --noEmit read.ts && echo ok
```
