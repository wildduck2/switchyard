---
id: the-event-model
title: The event model
summary: "Before a single handler is typed, you need the shape of the thing being handled: a DOM event travels through three phases — capture down to the target, then bubble back up — and `addEventListener` is how you hook into that journey. This lesson walks the phases, meets the `Event` type the DOM lib gives every handler, and confronts the one fact that trips up every beginner: `event.target` is typed `EventTarget | null`, deliberately wide, while `this` and `event.currentTarget` point at the element you attached to. Knowing which is which is the difference between a handler that type-checks and a cast-littered mess."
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
  - title: "MDN: Event bubbling and capture"
    url: https://developer.mozilla.org/en-US/docs/Learn_web_development/Core/Scripting/Event_bubbling
resources:
  - title: "MDN: EventTarget.addEventListener()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/EventTarget/addEventListener
    kind: docs
    note: "The full signature, including the options object with `capture`, `once` and `signal` — the third argument this lesson introduces and the cleanup module builds on."
  - title: "MDN: Event.currentTarget"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Event/currentTarget
    kind: reference
    note: "The property that always points at the element the listener is attached to, as opposed to `target`, which is where the event started."
---

## An event and its three phases

When something happens in a page — a click, a keystroke, a form submission — the browser creates an **event object** and sends it on a journey through the DOM tree. That journey has three phases, and understanding them is what makes event handling make sense instead of feeling like magic.

Say you have a `<button>` inside a `<form>` inside the `<body>`, and someone clicks the button. The event does not simply fire on the button. It travels:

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

First the **capture** phase: the event starts at the top of the tree and travels *down* toward the deepest element, passing through each ancestor. Then the **target** phase: it reaches the actual element that was clicked — the **target**. Then the **bubble** phase: it travels back *up* through the same ancestors to the top. A listener can run in either the capture phase or the bubble phase; by default, listeners run on the way up, during bubbling. This up-and-down trip is why a click on a button can be heard by a listener on the `<form>` around it — a fact this module's delegation-and-cleanup lesson turns into a technique.

## addEventListener and the typed Event

You hook into that journey with `addEventListener`. The DOM lib that ships with TypeScript — on by default, as [[the-dom-types]] covered — types the method so that the handler receives an `Event` object:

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

It type-checks. The `clickEvent` parameter did not need an annotation — the compiler read the event name `"click"` and inferred the parameter's type from it. `clickEvent.timeStamp` is a real property of every `Event`, so the access is allowed. The whole point of the DOM lib is that this just works: you get autocompletion and checking on the event object without writing a single type.

The base `Event` type carries the properties every event has, no matter its kind: `type` (the string `"click"`), `timeStamp`, `target`, `currentTarget`, and the methods `preventDefault()` and `stopPropagation()`. Specific events — a `KeyboardEvent`, a `SubmitEvent` — add more on top, which is the subject of the next lesson, on typed handlers.

```quiz
id: evm-three-phases
question: "In what order does a DOM event travel through the tree?"
options:
  - text: "Capture (root down to the target), then the target, then bubble (back up to the root)"
    correct: true
  - "Bubble up first, then capture down"
  - "Only ever straight to the target, with no travel"
  - "Target first, then capture, then bubble"
explain: "An event captures down from the root to the target, reaches the target, then bubbles back up. Listeners run during bubbling by default, which is why an ancestor can hear an event that started on a descendant."
```

## target is wide, this is narrow

Here is the fact that catches everyone. The event has a `target` property — the element where the event started — and you would expect it to be typed as an element you can read `.value` or `.textContent` from. It is not. `event.target` is typed `EventTarget | null`, and `EventTarget` is a bare interface with almost nothing on it. Try to reach through it:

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

Two errors, and both are the compiler being right. `target` is `EventTarget | null` — `null` because an event can be dispatched with no target at all, and `EventTarget` rather than a specific element because the type system genuinely cannot know what kind of element the event started on. A `click` listener on a `<div>` might fire for a click on any element nested inside it. So the compiler hands you the widest honest type and makes you prove what you have.

Why so wide? Because `target` answers "where did this start?", and the honest answer is "some event target, possibly none." The typed-handlers and delegation-and-cleanup lessons that follow show the narrowing that turns that wide type into a real element. For now, notice the deliberate design: the DOM lib refuses to lie about `target`.

## Reaching the attached element

There is a better-typed way to reach an element inside a handler, and it is the element you attached the listener to — not where the event started, but where it is being *heard*. In a **non-arrow** function, `this` is that element, and the compiler types it precisely:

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

The error is the reveal: the compiler assigned `this` the type `HTMLDivElement`, the exact element `querySelector("div")` returned, because that is the element the listener is bound to. (The assignment to `string` is just there to make the compiler print the type it inferred — swap the annotation away and the handler type-checks.) The property `event.currentTarget` points at the same element but is typed `EventTarget | null`, so `this` in a non-arrow handler is the more precise of the two.

There is a catch: `this` only works in a `function` expression, not an arrow. An arrow function captures `this` from the surrounding scope, so inside an arrow handler `this` is *not* the element. If you write arrow handlers — and most people do, for their shorter syntax — reach the element through the variable you already have (`box`) or narrow `event.currentTarget`. The next lessons lean on exactly that.

```quiz
id: evm-target-type
question: "Why is `event.target` typed `EventTarget | null` instead of, say, `HTMLButtonElement`?"
options:
  - text: "An event can be dispatched with no target, and the compiler cannot know which kind of element the event actually started on"
    correct: true
  - "It is a bug in the DOM lib that should be cast away"
  - "Because `target` is always null in TypeScript"
  - "Because buttons are not event targets"
explain: "`target` is where the event started, and that could be any nested element — or none. The DOM lib gives the widest honest type, `EventTarget | null`, and makes you narrow it. `this` in a non-arrow handler, by contrast, is typed as the attached element."
```

## Choosing the phase

By default a listener runs during the bubble phase. To run it during capture instead, pass an options object as the third argument with `capture: true` — and the DOM lib types that argument too:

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

It type-checks. The options object accepts `capture` (run during the capture phase), `once` (remove the listener automatically after it fires once), and `signal` (tie the listener's lifetime to an `AbortController`, which this module's delegation-and-cleanup lesson uses to remove listeners cleanly). You can also pass a bare boolean as the third argument — `true` is shorthand for `{ capture: true }` — but the options object is clearer and is the form to prefer.

```mistakes
- **Reading `event.target.value` directly.** `target` is `EventTarget | null`; it has no `.value`. You must narrow it to a real element first — `instanceof HTMLInputElement`, covered next — before any element property is available.
- **Using an arrow function and expecting `this` to be the element.** An arrow captures `this` from the outer scope. Only a `function` expression gets `this` typed as the attached element. In an arrow, use the element variable or `currentTarget`.
- **Confusing `target` with `currentTarget`.** `target` is where the event started (wide, nullable). `currentTarget` is the element the listener is attached to. They differ whenever an event bubbles up from a descendant.
- **Thinking every event skips straight to the element.** It captures down and bubbles up through every ancestor. That trip is what makes a listener on a parent able to hear a descendant's event.
```

## Practice

```task
id: evm-narrow-this
title: Type-check a handler that reads the attached element
goal: |
  Work in `~/lab/typed-forms-and-events/model`. Write `heard.ts` with a `<div>` selected by `document.querySelector("div")!`, and attach a `click` listener using a **non-arrow** `function` expression. Inside it, read `this.id` into a `const` annotated `string` and nothing else — proving `this` is typed as the element (which has an `id: string` property).

  The file must type-check cleanly: run `tsc --noEmit heard.ts` and confirm it is silent and exits 0.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/model
hints:
  - 'Use a `function` expression, not an arrow, so `this` is the element.'
  - 'Every `HTMLElement` has an `id` property typed `string`, so `const tag: string = this.id` type-checks.'
  - 'A clean `tsc --noEmit` prints nothing; capture `echo "exit $?"`.'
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
  Still in `~/lab/typed-forms-and-events/model`, write `wide.ts` that attaches an `input` listener to a selected `<form>` and tries to read `event.target.value` directly, with no narrowing. Run `tsc --noEmit wide.ts` and confirm the compiler **rejects** it — proof that `target` is `EventTarget | null`, not an element.

  The check below asserts the compile fails and the message mentions `EventTarget`.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/model
hints:
  - 'Select the form with `document.querySelector("form")!`.'
  - 'Read `formEvent.target.value` with no `instanceof` check.'
  - 'The error you want is TS2339 — `Property ''value'' does not exist on type ''EventTarget''`.'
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
