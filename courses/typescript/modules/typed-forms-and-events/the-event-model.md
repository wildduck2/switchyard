---
id: the-event-model
title: The event model
summary: "Before you type a handler, you need the shape of what it handles. A DOM event travels through three phases, capture down to the target, the target itself and bubbling back up, and `addEventListener` is how you hook into that trip. This lesson walks the phases and meets the `Event` type that the DOM lib gives every handler. It also covers the fact that trips up most beginners. `event.target` is typed `EventTarget | null`, which is wide on purpose, while `this` and `event.currentTarget` point at the element that you attached to. Knowing which is which is the difference between a handler that type-checks and one full of casts."
minutes: 24
objectives:
  - "Trace an event through the capture, target and bubble phases"
  - "Attach a listener with `addEventListener` and read the typed `Event` it passes"
  - "Explain why `event.target` is `EventTarget | null` and must be narrowed"
  - "Reach the attached element through `this` in a non-arrow handler, typed as that element"
  - "Choose the capture phase with the options argument"
sources:
  - title: "TypeScript Handbook: DOM Manipulation"
    url: https://www.typescriptlang.org/docs/handbook/dom-manipulation.html
  - title: "MDN: Event"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Event
  - title: "MDN: Event Bubbling"
    url: https://developer.mozilla.org/en-US/docs/Learn_web_development/Core/Scripting/Event_bubbling
resources:
  - title: "MDN: EventTarget.addEventListener()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/EventTarget/addEventListener
    kind: docs
    note: "The full signature, including the options object with `capture`, `once` and `signal`, the third argument that this lesson introduces and that the cleanup lesson builds on."
  - title: "MDN: Event.currentTarget"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Event/currentTarget
    kind: reference
    note: "The property that always points at the element that the listener is attached to, as opposed to `target`, which is where the event started."
---

## An event and its three phases

When something happens in a page, such as a click, a keystroke or a form submission, the browser creates an *event object* and sends it on a trip through the DOM tree. The trip has three phases, and once you know them, event handling stops being a mystery.

Say you have a `<button>` inside a `<form>` inside the `<body>`, and someone clicks the button. The event does not fire on the button alone. It travels like this:

```text
  capture phase          target phase         bubble phase
  (root → down)                                (up → root)

  document                  <button>              document
     │                     the deepest               ▲
     ▼                     element the               │
   <body>                  event reached           <body>
     │                   ("the target")              ▲
     ▼                                                │
   <form>  ───────────────────────────────────────► <form>
     │                                                ▲
     ▼                                                │
  <button> ──────────────► target ◄──────────────── <button>
```

First comes the capture phase. The event starts at the top of the tree and travels down toward the deepest element, passing through each ancestor. Then comes the target phase, when it reaches the element that was clicked, called the *target*. Last comes the bubble phase, when it travels back up through the same ancestors to the top. A listener can run in the capture phase or in the bubble phase, and by default, listeners run on the way up, during bubbling. This trip down and up is why a listener on the `<form>` around a button can hear a click on the button. The delegation and cleanup lesson in this module turns that fact into a technique.

## addEventListener and the typed Event

You hook into that trip with `addEventListener`. The DOM lib that ships with TypeScript, which is on by default, as [[the-dom-types]] covers, types the method so that the handler receives an `Event` object:

```console runnable
$ mkdir -p ~/lab/typed-forms-and-events/model

$ cd ~/lab/typed-forms-and-events/model

$ cat > listen.ts <<'EOF'
const button = document.querySelector("button")!
button.addEventListener("click", (clickEvent) => {
  console.log("clicked at", clickEvent.timeStamp)
})
EOF

$ tsc --noEmit listen.ts

$ echo "exit $?"
exit 0
```

`tsc` prints nothing, and `echo` prints `exit 0`, so the file type-checks. The `clickEvent` parameter did not need an annotation. The compiler read the event name `"click"` and inferred the type of the parameter from it, a kind of `Event` that the next lesson names. `timeStamp` is a property of every `Event`, so the access is allowed. That is the point of the DOM lib. You get completion and checking on the event object without writing a single type.

The base `Event` type carries the properties that every event has, whatever its kind. They are `type`, such as the string `"click"`, `timeStamp`, `target` and `currentTarget`, plus the methods `preventDefault()` and `stopPropagation()`. Specific events, such as a `KeyboardEvent` or a `SubmitEvent`, add more on top, and the next lesson, on typed handlers, covers them.

```quiz
id: evm-three-phases
question: "In what order does a DOM event travel through the tree?"
options:
  - text: "Capture, target, then bubble, because it goes down from the root, reaches the target and goes back up"
    correct: true
  - "Bubble, then capture, because it goes up first and comes back down"
  - "Target only, because the event goes straight to the element"
  - "Target, capture, then bubble, because it starts where the click happened"
explain: "An event captures down from the root to the target, reaches the target and then bubbles back up. Listeners run during bubbling by default, which is why an ancestor can hear an event that started on a descendant."
```

## target is wide, this is narrow

The event has a `target` property, the element where the event started, and you would expect it to be typed as an element that you can read `.value` or `.textContent` from. It is not. `event.target` is typed `EventTarget | null`, and `EventTarget` is a bare interface with almost nothing on it. Try to read through it:

```console runnable
$ cat > target.ts <<'EOF'
const button = document.querySelector("button")!
button.addEventListener("click", (clickEvent) => {
  console.log(clickEvent.target.value)
})
EOF

$ tsc --noEmit target.ts
target.ts(3,15): error TS18047: 'clickEvent.target' is possibly 'null'.
target.ts(3,33): error TS2339: Property 'value' does not exist on type 'EventTarget'.
```

There are two errors, and the compiler is right about both. The `TS18047` at `(3,15)` points at `clickEvent.target`, which may be `null`, because an event object that has not been dispatched yet has no target. The `TS2339` at `(3,33)` points at `value`, which `EventTarget` does not have. The type is `EventTarget` rather than a specific element, because the type system cannot know what kind of element the event started on. A `click` listener on a `<div>` might fire for a click on any element nested inside it. So the compiler hands you the widest accurate type and makes you prove what you have.

The type is that wide because `target` answers the question "where did this start?", and the accurate answer is "some event target, possibly none". The typed handlers and delegation lessons that follow show the narrowing that turns that wide type into a real element. For now, notice that the design is deliberate, and the DOM lib does not pretend to know more about `target` than it does.

## Reaching the attached element

There is a better-typed way to reach an element inside a handler, the element that you attached the listener to. That is not where the event started but where it is being heard. In a function that is not an arrow, `this` is that element, and the compiler types it precisely:

```console runnable
$ cat > thisbox.ts <<'EOF'
const box = document.querySelector("div")!
box.addEventListener("click", function () {
  const self: string = this
})
EOF

$ tsc --noEmit thisbox.ts
thisbox.ts(3,9): error TS2322: Type 'HTMLDivElement' is not assignable to type 'string'.
```

The error at `(3,9)`, the name `self`, shows the type. The compiler gave `this` the type `HTMLDivElement`, the element that `querySelector("div")` returned, because that is the element the listener is bound to. The assignment to `string` is there only to make the compiler print the type that it inferred. Remove the annotation, and the handler type-checks. The property `event.currentTarget` points at the same element but is typed `EventTarget | null`, so `this` in a handler that is not an arrow is the more precise of the two.

There is a catch. `this` works only in a `function` expression, not in an arrow. An arrow function captures `this` from the surrounding scope, so inside an arrow handler, `this` is not the element. If you write arrow handlers, as most people do for the shorter syntax, reach the element through the variable that you already have, such as `box`, or narrow `event.currentTarget`. The next lessons rely on that.

```quiz
id: evm-target-type
question: "Why is `event.target` typed `EventTarget | null` instead of, say, `HTMLButtonElement`?"
options:
  - text: "Accuracy, because the event may have no target and the compiler cannot know which element it started on"
    correct: true
  - "A bug, because the DOM lib should type it as the element and you should cast it away"
  - "Null safety, because `target` is always `null` in TypeScript"
  - "Element rules, because buttons are not event targets"
explain: "`target` is where the event started, and that could be any nested element, or none. The DOM lib gives the widest accurate type, `EventTarget | null`, and makes you narrow it. `this` in a handler that is not an arrow is typed as the attached element instead."
```

## Choosing the phase

By default, a listener runs during the bubble phase. To run it during capture instead, pass an options object with `capture: true` as the third argument. The DOM lib types that argument too:

```console runnable
$ cat > phase.ts <<'EOF'
const form = document.querySelector("form")!
form.addEventListener(
  "click",
  (clickEvent) => console.log("form heard a click"),
  { capture: true },
)
EOF

$ tsc --noEmit phase.ts

$ echo "exit $?"
exit 0
```

`tsc` prints nothing, and `echo` prints `exit 0`, so it type-checks. The options object accepts three settings. `capture` runs the listener during the capture phase. `once` removes the listener after it fires once. `signal` ties the life of the listener to an `AbortController`, which the delegation and cleanup lesson in this module uses to remove listeners cleanly. You can also pass a bare boolean as the third argument, where `true` is short for `{ capture: true }`, but the options object is clearer and is the form to prefer.

```mistakes
- **Reading `event.target.value` directly.** `target` is `EventTarget | null`, and it has no `.value`. Narrow it to a real element first, with `instanceof HTMLInputElement` as the next lesson shows, before any element property is available.
- **Using an arrow function and expecting `this` to be the element.** An arrow captures `this` from the outer scope. Only a `function` expression gets `this` typed as the attached element. In an arrow, use the element variable or `currentTarget`.
- **Confusing `target` with `currentTarget`.** `target` is where the event started, and its type is wide and nullable. `currentTarget` is the element that the listener is attached to. They differ whenever an event bubbles up from a descendant.
- **Thinking every event goes straight to the element.** It captures down and bubbles up through every ancestor. That trip is what lets a listener on a parent hear an event from a descendant.
```

## Practice

```task
id: evm-narrow-this
title: Type-check a handler that reads the attached element
goal: |
  Work in `~/lab/typed-forms-and-events/model`. Write `heard.ts` with a `<div>` selected by `document.querySelector("div")!`, and attach a `click` listener with a `function` expression, not an arrow. Inside it, read `this.id` into a `const` annotated `string`. That type-checks only if `this` is typed as the element, which has an `id: string` property.

  One check runs `tsc --noEmit heard.ts`, which must report no errors. Another looks for `function` and `this` in `heard.ts`.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/model
hints:
  - 'Use a `function` expression, not an arrow, so that `this` is the element.'
  - 'Every `HTMLElement` has an `id` property typed `string`, so `const tag: string = this.id` type-checks.'
  - 'A clean `tsc --noEmit` prints nothing, and `echo "exit $?"` then prints `exit 0`.'
checks:
  - name: The handler type-checks cleanly
    run: cd /home/learner/lab/typed-forms-and-events/model && tsc --noEmit heard.ts && echo clean
    expect: clean
  - name: It uses a non-arrow function and reads this
    run: cd /home/learner/lab/typed-forms-and-events/model && grep -q 'function' heard.ts && grep -q 'this' heard.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typed-forms-and-events/model
  cat > heard.ts <<'EOF'
  const box = document.querySelector("div")!
  box.addEventListener("click", function () {
    const tag: string = this.id
    console.log(tag)
  })
  EOF
  tsc --noEmit heard.ts && echo clean
```

```task
id: evm-target-is-wide
title: Watch the compiler reject a wide target
goal: |
  Work in `~/lab/typed-forms-and-events/model`. Write `wide.ts` that attaches an `input` listener to a selected `<form>` and reads `event.target.value` directly, with no narrowing. The compiler rejects it, because `target` is `EventTarget | null`, not an element.

  The file is meant to fail the type check. One check runs `tsc --noEmit wide.ts` and looks for `EventTarget` in its output.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/model
hints:
  - 'Select the form with `document.querySelector("form")!`.'
  - 'Read `formEvent.target.value` with no `instanceof` check.'
  - 'The error to look for is TS2339, `Property ''value'' does not exist on type ''EventTarget''`.'
checks:
  - name: The direct target read is rejected, naming EventTarget
    run: 'cd /home/learner/lab/typed-forms-and-events/model && tsc --noEmit wide.ts 2>&1 | grep -q "EventTarget" && echo rejected'
    expect: rejected
solution: |
  cd ~/lab/typed-forms-and-events/model
  cat > wide.ts <<'EOF'
  const form = document.querySelector("form")!
  form.addEventListener("input", (formEvent) => {
    console.log(formEvent.target.value)
  })
  EOF
  tsc --noEmit wide.ts 2>&1 | grep "EventTarget"
```
