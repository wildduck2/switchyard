---
id: typed-handlers
title: Typed handlers
summary: "The DOM lib maps each event name to the exact event type that the name produces, so a `\"keydown\"` handler receives a `KeyboardEvent` and a `\"submit\"` handler receives a `SubmitEvent`, with no annotation from you. This lesson reads that mapping from the compiler and shows how to annotate the parameter of a handler when you want to. It also turns the wide `event.target` from the last lesson into a real element with `instanceof`, the narrowing that you use in almost every handler you write."
minutes: 25
objectives:
  - "Rely on the mapping from event name to event type that types the parameter of a handler"
  - "Name the specific event type that each common event produces"
  - "Annotate a handler parameter explicitly, and know why a wider annotation still fits"
  - "Narrow `event.target` to a concrete element with `instanceof`"
  - "Read element-specific properties only after narrowing"
sources:
  - title: "TypeScript Handbook: DOM Manipulation"
    url: https://www.typescriptlang.org/docs/handbook/dom-manipulation.html
  - title: "MDN: EventTarget.addEventListener()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/EventTarget/addEventListener
  - title: "TypeScript Handbook: Narrowing, instanceof Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#instanceof-narrowing
resources:
  - title: "MDN: KeyboardEvent"
    url: https://developer.mozilla.org/en-US/docs/Web/API/KeyboardEvent
    kind: reference
    note: "The event that a `keydown` or `keyup` handler receives, with the `key` and `code` properties that this lesson reads after the compiler infers the type."
  - title: "MDN: MouseEvent"
    url: https://developer.mozilla.org/en-US/docs/Web/API/MouseEvent
    kind: reference
    note: "The base type that the `PointerEvent` of a `click` handler extends, with `clientX`, `clientY` and the button properties, which is why a `MouseEvent` annotation still fits a click handler."
---

## The event map

In the last lesson, the parameter of a `click` handler was typed without any annotation from you. That is not a trick special to `click`. The DOM lib carries an interface, `HTMLElementEventMap`, that maps every event name to the exact event type that it produces, and `addEventListener` is overloaded to look the name up in that map. So the type you get depends on the string you pass. Read it from the compiler by assigning the parameter to a type that it is not, and let the error name it:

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

Each error names the type that the compiler inferred for that handler, and they are all different. `keydown` gives a `KeyboardEvent`, `input` gives an `InputEvent`, and `submit` gives a `SubmitEvent`. `change` gives a plain `Event`, because a change carries no information beyond the fact that something changed. Assigning each one to `string` only makes the compiler print the type. Delete those lines, and the handlers type-check. The most common event of all is the click:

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

A `click` is a `PointerEvent`, not the `MouseEvent` that older material leads you to expect. Modern browsers deliver clicks as pointer events, and the DOM lib followed. `PointerEvent` extends `MouseEvent`, so everything that a mouse event offers, such as `clientX` and `button`, is there too, plus pointer details such as `pressure`. These are the mappings to remember:

| Event name | Handler parameter type | What it adds over `Event` |
|------------|------------------------|---------------------------|
| `"click"`, `"pointermove"` | `PointerEvent` | `clientX`, `clientY`, `button`, `pressure` |
| `"keydown"`, `"keyup"` | `KeyboardEvent` | `key`, `code`, `altKey`, `ctrlKey` |
| `"input"` | `InputEvent` | `data`, `inputType` |
| `"submit"` | `SubmitEvent` | `submitter` |
| `"focus"`, `"blur"` | `FocusEvent` | `relatedTarget` |
| `"change"` | `Event` | nothing, because the name is all the information |

```quiz
id: th-click-type
question: "What type is the parameter of a `click` handler added with `addEventListener`?"
options:
  - text: "`PointerEvent`, because the DOM lib maps `\"click\"` to it, and it extends `MouseEvent`"
    correct: true
  - "`MouseEvent`, because a click comes from a mouse"
  - "`Event`, because handlers get the base type"
  - "`ClickEvent`, because each event name has a type of its own"
explain: "The DOM lib maps `\"click\"` to `PointerEvent`. Because `PointerEvent` extends `MouseEvent`, properties such as `clientX` are still available, but the inferred type is `PointerEvent`, not `MouseEvent`."
```

## Annotating the parameter

You can let the mapping infer the type, which is the usual choice, or annotate the parameter yourself. When you annotate, the event that the map produces must be assignable to the type you write. A wider type works, because a handler that accepts a `MouseEvent` can handle the `PointerEvent` that it is given, and a `PointerEvent` is a `MouseEvent`:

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

`tsc` prints nothing, and `echo` prints `exit 0`, so both handlers type-check. The `click` handler annotates its parameter as `MouseEvent` and reads `clientX`, which works, because the real `PointerEvent` has it. An annotation that is too narrow is rejected. A handler that demands a `KeyboardEvent` cannot be attached to `"click"`, and `tsc` reports `TS2769`, no overload matches this call. The rule follows from how function types relate, where a handler is more flexible when it asks for less. In practice, you rarely annotate at all, because the inference is already exact.

## Narrowing the target to an element

The second handler above also shows a step that you will take constantly, turning `event.target` into a real element. It does so with a cast, `as HTMLInputElement`. The last lesson showed that `target` is `EventTarget | null` and carries no element properties. The clean way to reach an element is `instanceof`, which both checks at runtime and narrows the type:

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

`tsc` prints nothing, and `echo` prints `exit 0`. Inside the `if`, `field` is no longer `EventTarget | null`. The compiler narrows it to `HTMLInputElement`, and `.value` is available with full typing. `instanceof HTMLInputElement` is a real runtime test of whether the element is an `<input>`, and it doubles as a type guard. So there is no cast and nothing unchecked. If the element is an input, you get its `value`, and if it is not, the branch is skipped. This is the narrowing from [[narrowing]] and [[type-guards-and-assertions]], applied to the DOM. Casting with `as HTMLInputElement`, as the earlier `handlers.ts` did, is shorter but unchecked. Use `instanceof` whenever you are not already certain what the element is.

```quiz
id: th-narrow-target
question: "What is the safe way to read `.value` off `event.target` in an input handler?"
options:
  - text: "Narrow it with `instanceof HTMLInputElement`, because the check also narrows the type inside the branch"
    correct: true
  - "Read `event.target.value` directly, because the DOM lib allows it"
  - "Annotate the handler parameter as `HTMLInputElement`, because that types the target"
  - "There is no way, because `target` never has a value"
explain: "`event.target` is `EventTarget | null`. `instanceof HTMLInputElement` is a runtime check that also narrows the type, so inside the branch `.value` is available with no cast. A direct read is rejected. You cannot annotate the handler parameter as an element either, because the parameter is the event, not the element."
```

```mistakes
- **Expecting a `click` to be a `MouseEvent`.** The inferred type is `PointerEvent`. It extends `MouseEvent`, so the mouse properties are there, but code that expects the type to be exactly `MouseEvent` is wrong.
- **Annotating the parameter of a handler too narrowly.** Writing `(e: KeyboardEvent)` on a `"click"` listener is rejected with `TS2769`. If you annotate at all, use the type of the event itself or a wider one.
- **Casting `event.target` with `as` when you are not sure.** `as HTMLInputElement` silences the compiler without checking. If the target might be something else, `instanceof` checks it and narrows the type.
- **Using `event.target` when you mean the attached element.** `target` is where the event started. For the element that the listener is on, use `currentTarget` after narrowing it, or `this` in a handler that is not an arrow.
```

## Practice

```task
id: th-keyboard-key
title: Read a key off a typed keydown handler
goal: |
  Work in `~/lab/typed-forms-and-events/handlers`. Write `keys.ts` that selects an `<input>` and attaches a `keydown` listener. Inside it, log `event.key`, a property of `KeyboardEvent` that the compiler knows about because the event name typed the parameter. Use no annotation and no cast.

  One check runs `tsc --noEmit keys.ts`, which must report no errors, and looks for `.key` in `keys.ts`.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/handlers
hints:
  - 'Select the input with `document.querySelector("input")!`.'
  - 'The parameter of a `keydown` handler is a `KeyboardEvent`, which has `key: string`.'
  - 'Do not annotate the parameter. Let the event name infer it.'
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
  Work in `~/lab/typed-forms-and-events/handlers`. Write `read.ts` that attaches an `input` listener to a selected `<form>`, narrows `event.target` with `instanceof HTMLInputElement` and logs `.value` inside the narrowed branch. Use no cast, so that the narrowing alone makes `.value` available.

  One check runs `tsc --noEmit read.ts`, which must report no errors. It also looks for `instanceof HTMLInputElement` in `read.ts` and fails if it finds `as HTMLInputElement`.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/handlers
hints:
  - 'Store `event.target` in a `const`, and then test `if (field instanceof HTMLInputElement)`.'
  - 'Inside the branch, `field.value` is typed `string`.'
  - 'Use no `as` cast, because the check rejects one.'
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
