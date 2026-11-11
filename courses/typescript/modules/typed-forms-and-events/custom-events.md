---
id: custom-events
title: Custom events
summary: "The browser's events are not the only events you can send. `CustomEvent` lets one part of a program announce that something happened and carry structured data along with it, in the `detail` property — and TypeScript types that `detail` through `CustomEvent`'s type parameter. This lesson creates a typed custom event, dispatches it on an `EventTarget`, and then closes the last gap: teaching `addEventListener` about your event by merging it into the DOM's event map, so a listener for your event name receives the right `detail` type with no cast."
minutes: 24
objectives:
  - "Create a `CustomEvent<Detail>` and read its typed `detail`"
  - "Dispatch a custom event on an `EventTarget`"
  - "Explain that `detail` is where a custom event carries its payload"
  - "Merge a custom event into `HTMLElementEventMap` so listeners are typed"
  - "Read the typed `detail` inside a handler added by event name"
sources:
  - title: "MDN: CustomEvent"
    url: https://developer.mozilla.org/en-US/docs/Web/API/CustomEvent
  - title: "MDN: EventTarget.dispatchEvent()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/EventTarget/dispatchEvent
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
resources:
  - title: "MDN: CustomEvent.detail"
    url: https://developer.mozilla.org/en-US/docs/Web/API/CustomEvent/detail
    kind: reference
    note: "The read-only property that carries whatever you passed as `detail` when you built the event — the one place a custom event's payload lives."
  - title: "MDN: Creating and triggering events"
    url: https://developer.mozilla.org/en-US/docs/Web/Events/Creating_and_triggering_events
    kind: docs
    note: "The runtime pattern behind this lesson: construct an event, dispatch it on a target, and let listeners react — the browser-side view of what the types describe."
---

## An event that carries data

A plain `Event` says only *what* happened — its `type` string. A `CustomEvent` can also say *with what*: it has a `detail` property that holds any payload you attach. TypeScript types that payload through `CustomEvent`'s type parameter, so `detail` is not `any` — it is exactly the shape you declared:

```console runnable
$ mkdir -p ~/lab/typed-forms-and-events/events

$ cd ~/lab/typed-forms-and-events/events

$ cat > cedetail.ts <<'EOF'
interface SavedDetail {
  id: number
  title: string
}

const saved = new CustomEvent<SavedDetail>("saved", {
  detail: { id: 7, title: "Draft" },
})

const title: string = saved.detail.title
console.log(title)
EOF

$ tsc --noEmit cedetail.ts

$ echo "exit $?"
exit 0
```

`new CustomEvent<SavedDetail>(...)` ties the event's `detail` to the `SavedDetail` interface. From then on, `saved.detail.title` is a `string` and `saved.detail.id` is a `number`, both fully typed and autocompleted. Pass a `detail` that does not match the interface, or read a field that is not on it, and the compiler rejects it — the payload is as checked as any other typed value. The second argument is an options object; `detail` is its most important field (there are also `bubbles` and `cancelable`, which control how the event travels).

```quiz
id: ce-detail
question: "Where does a `CustomEvent` carry the data you attach to it?"
options:
  - text: "In its `detail` property, typed by `CustomEvent`'s type parameter"
    correct: true
  - "In its `type` property"
  - "In its `target` property"
  - "Directly as properties on the event object"
explain: "A custom event's payload lives in `detail`. Writing `new CustomEvent<Detail>(...)` types that `detail` as `Detail`, so reading it is fully checked — not `any`."
```

## Dispatching it

A custom event is only useful once something sends it and something else hears it. You dispatch it on an `EventTarget` — any element is one, and you can also make a bare `EventTarget` to use as a message bus. A listener added for the event name reads the payload off `detail`:

```console
$ cat > bus.ts <<'EOF'
const bus = new EventTarget()

bus.addEventListener("saved", (busEvent) => {
  const detail = (busEvent as CustomEvent<{ id: number; title: string }>).detail
  console.log("saved:", detail.id, detail.title)
})

bus.dispatchEvent(
  new CustomEvent("saved", { detail: { id: 7, title: "Draft" } }),
)
EOF

$ node bus.ts
saved: 7 Draft
```

The flow is: build the event with its `detail`, call `dispatchEvent` on the target, and every listener registered for `"saved"` runs synchronously. `CustomEvent` and `EventTarget` exist both in the browser and in modern Node, which is why this runs at the terminal at all. But notice the cast: `busEvent` arrives typed as the base `Event`, so reaching `detail` needs `as CustomEvent<...>`. A bare `EventTarget` does not know which event names carry which details — so you are back to casting, the very thing this module keeps trying to avoid. The next section removes it.

## Teaching addEventListener your event

On an `HTMLElement`, the cast is avoidable. Remember from the typed-handlers lesson that `addEventListener` looks the event name up in the `HTMLElementEventMap` interface. That interface is open — you can **merge** a new entry into it, mapping your event name to your `CustomEvent` type, and then every listener for that name is typed automatically. This is the [[declaration-merging-and-augmentation]] technique pointed at the DOM:

```console runnable
$ cat > typedmap.ts <<'EOF'
interface SavedDetail {
  id: number
  title: string
}

declare global {
  interface HTMLElementEventMap {
    saved: CustomEvent<SavedDetail>
  }
}

const editor = document.querySelector("div")!
editor.addEventListener("saved", (savedEvent) => {
  console.log(savedEvent.detail.id, savedEvent.detail.title)
})

export {}
EOF

$ tsc --noEmit typedmap.ts

$ echo "exit $?"
exit 0
```

It type-checks with no cast. The `declare global { interface HTMLElementEventMap { ... } }` block adds `saved` to the DOM's event map; because interfaces merge, this *adds to* the built-in map rather than replacing it. Now `editor.addEventListener("saved", ...)` infers the handler parameter as `CustomEvent<SavedDetail>`, so `savedEvent.detail.id` and `.title` are typed directly. The `export {}` at the bottom turns the file into a module, which `declare global` requires — without it, `declare global` is an error, since there is no outer scope to reach into. This is the clean end state: your own events, dispatched and heard, with the same full typing the browser's built-in events get.

```quiz
id: ce-event-map
question: "How do you make `element.addEventListener(\"saved\", ...)` type its handler as `CustomEvent<SavedDetail>` with no cast?"
options:
  - text: "Merge `saved: CustomEvent<SavedDetail>` into `HTMLElementEventMap` with `declare global`"
    correct: true
  - "Cast the element to `any` first"
  - "Pass the type as `addEventListener<SavedDetail>(...)`"
  - "It is impossible; custom events always need a cast"
explain: "`addEventListener` reads the event name from `HTMLElementEventMap`. Merging your event name and its `CustomEvent` type into that interface (inside `declare global`, in a module) makes the lookup find your type, so the handler parameter is inferred with no cast."
```

```mistakes
- **Reading a custom payload off anything but `detail`.** The data you pass lives in `event.detail`, not as top-level properties on the event. `event.id` is not where you put `id`.
- **Dispatching on a bare `EventTarget` and expecting typed handlers.** A plain `EventTarget` has no event map, so its listeners get the base `Event` and you must cast. Dispatch on an element and merge the event map for typing.
- **Forgetting `export {}` with `declare global`.** `declare global` only works inside a module. A file with no imports or exports is a script; add `export {}` to make it a module, or the augmentation is an error.
- **Replacing `HTMLElementEventMap` instead of merging it.** You add one entry; interface merging keeps all the built-in events. You never redefine the whole map.
```

## Practice

```task
id: ce-typed-detail
title: Build a typed CustomEvent
goal: |
  Work in `~/lab/typed-forms-and-events/events`. Write `made.ts` with an interface `Progress = { percent: number; label: string }`, build a `new CustomEvent<Progress>("progress", { detail: { percent: 50, label: "half" } })` stored in a `const madeEvent`, and read `madeEvent.detail.label` into a `const` annotated `string`, then log it. It must type-check with `tsc --noEmit made.ts`.

  Name the event variable `madeEvent`, not `event` — `event` is a DOM global, and shadowing it with a `const` is an error (TS2451), the collision trap this part introduced.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/events
hints:
  - 'Pass the detail type as the type parameter: `new CustomEvent<Progress>(...)`.'
  - 'The second argument is `{ detail: { percent: 50, label: "half" } }`.'
  - 'Call the variable `madeEvent`; `madeEvent.detail.label` is typed `string`.'
checks:
  - name: It builds a typed CustomEvent and type-checks
    run: cd /home/learner/lab/typed-forms-and-events/events && tsc --noEmit made.ts && grep -q 'CustomEvent<Progress>' made.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typed-forms-and-events/events
  cat > made.ts <<'EOF'
  interface Progress {
    percent: number
    label: string
  }

  const madeEvent = new CustomEvent<Progress>("progress", {
    detail: { percent: 50, label: "half" },
  })

  const label: string = madeEvent.detail.label
  console.log(label)
  EOF
  tsc --noEmit made.ts && grep -q 'CustomEvent<Progress>' made.ts && echo ok
```

```task
id: ce-merge-map
title: Merge a custom event into the DOM event map
goal: |
  Still in `~/lab/typed-forms-and-events/events`, write `merge.ts` that declares an interface `RowDetail = { index: number }`, merges `rowselected: CustomEvent<RowDetail>` into `HTMLElementEventMap` with `declare global`, then selects a `<div>` and attaches a `rowselected` listener that logs `event.detail.index` — with no cast. Remember the `export {}`. It must type-check with `tsc --noEmit merge.ts`.

  Use a made-up event name like `rowselected`. A built-in name such as `progress` is already in the map (as `ProgressEvent`), and merging a different type onto it is rejected (TS2430).
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/events
hints:
  - 'Wrap the interface merge in `declare global { interface HTMLElementEventMap { ... } }`.'
  - 'End the file with `export {}` so `declare global` is allowed.'
  - 'Inside the handler, `event.detail.index` is typed `number` — no `as` needed.'
checks:
  - name: It merges the event map and type-checks with no cast
    run: 'cd /home/learner/lab/typed-forms-and-events/events && tsc --noEmit merge.ts && grep -q "HTMLElementEventMap" merge.ts && ! grep -q "as CustomEvent" merge.ts && echo ok'
    expect: ok
solution: |
  cd ~/lab/typed-forms-and-events/events
  cat > merge.ts <<'EOF'
  interface RowDetail {
    index: number
  }

  declare global {
    interface HTMLElementEventMap {
      rowselected: CustomEvent<RowDetail>
    }
  }

  const table = document.querySelector("div")!
  table.addEventListener("rowselected", (rowEvent) => {
    console.log(rowEvent.detail.index)
  })

  export {}
  EOF
  tsc --noEmit merge.ts && grep -q "HTMLElementEventMap" merge.ts && echo ok
```
