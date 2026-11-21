---
id: custom-events
title: Custom events
summary: "The events of the browser are not the only events you can send. `CustomEvent` lets one part of a program announce that something happened and carry structured data with it in the `detail` property, and TypeScript types that `detail` through the type parameter of `CustomEvent`. This lesson creates a typed custom event and dispatches it on an `EventTarget`. Then it closes the last gap. It tells `addEventListener` about your event by merging it into the event map of the DOM, so a listener for your event name receives the right `detail` type with no cast."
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
    note: "The read-only property that carries whatever you passed as `detail` when you built the event, the one place a custom event's payload lives."
  - title: "MDN: Creating and Triggering Events"
    url: https://developer.mozilla.org/en-US/docs/Web/Events/Creating_and_triggering_events
    kind: docs
    note: "The runtime pattern behind this lesson. Construct an event, dispatch it on a target and let listeners react, which is the browser side of what the types describe."
---

## An event that carries data

A plain `Event` says only what happened, in its `type` string. A `CustomEvent` can also carry data, in a `detail` property that holds any payload you attach. TypeScript types that payload through the type parameter of `CustomEvent`, so `detail` is not `any`. It has exactly the shape that you declared:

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

`tsc` prints nothing, and `echo` prints `exit 0`. `new CustomEvent<SavedDetail>(...)` ties the `detail` of the event to the `SavedDetail` interface. From then on, `saved.detail.title` is a `string` and `saved.detail.id` is a `number`, both fully typed and offered by completion. Pass a `detail` that does not match the interface, or read a field that is not on it, and the compiler rejects it. The payload is as checked as any other typed value. The second argument is an options object, and `detail` is its most important field. It also takes `bubbles` and `cancelable`, which control how the event travels.

```quiz
id: ce-detail
question: "Where does a `CustomEvent` carry the data you attach to it?"
options:
  - text: "In `detail`, because that property holds the payload, typed by the type parameter of `CustomEvent`"
    correct: true
  - "In `type`, because the event name carries the data"
  - "In `target`, because the target holds what was sent"
  - "On the event itself, because each field becomes a property of the event"
explain: "The payload of a custom event lives in `detail`. Writing `new CustomEvent<Detail>(...)` types that `detail` as `Detail`, so reading it is fully checked, not `any`."
```

## Dispatching it

A custom event is useful only once something sends it and something else hears it. You dispatch it on an `EventTarget`. Any element is one, and you can also make a bare `EventTarget` to use as a message bus. A listener added for the event name reads the payload from `detail`:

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

You build the event with its `detail` and call `dispatchEvent` on the target, and every listener registered for `"saved"` runs synchronously and prints `saved: 7 Draft`. `CustomEvent` and `EventTarget` exist both in the browser and in modern Node, which is why this runs at the terminal. But notice the cast. `busEvent` arrives typed as the base `Event`, so reaching `detail` needs `as CustomEvent<...>`. A bare `EventTarget` does not know which event names carry which details, so you are back to casting, the thing that this module keeps trying to avoid. The next section removes it.

## Telling addEventListener about your event

On an `HTMLElement`, you can avoid the cast. The typed handlers lesson showed that `addEventListener` looks the event name up in the `HTMLElementEventMap` interface. That interface is open. You can merge a new entry into it that maps your event name to your `CustomEvent` type, and then every listener for that name is typed for you. [[declaration-merging-and-augmentation]] covers this kind of merge, here applied to the DOM:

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

`tsc` prints nothing, and `echo` prints `exit 0`, so it type-checks with no cast. The `declare global { interface HTMLElementEventMap { ... } }` block adds `saved` to the event map of the DOM. Because interfaces merge, this adds to the built-in map rather than replacing it. Now `editor.addEventListener("saved", ...)` infers the handler parameter as `CustomEvent<SavedDetail>`, so `savedEvent.detail.id` and `.title` are typed directly. The `export {}` at the bottom turns the file into a module, which `declare global` requires. Without it, `declare global` is error `TS2669`, which says that augmentations for the global scope must be nested in a module. This is the clean end state, your own events dispatched and heard, with the same full typing that the built-in events of the browser get.

```quiz
id: ce-event-map
question: "How do you make `element.addEventListener(\"saved\", ...)` type its handler as `CustomEvent<SavedDetail>` with no cast?"
options:
  - text: "Merge `saved: CustomEvent<SavedDetail>` into `HTMLElementEventMap`, because `addEventListener` looks names up there"
    correct: true
  - "Cast the element to `any` first, because that types the handler"
  - "Pass the type as `addEventListener<SavedDetail>(...)`, because the method takes the detail type"
  - "You cannot, because custom events always need a cast"
explain: "`addEventListener` looks the event name up in `HTMLElementEventMap`. Merging your event name and its `CustomEvent` type into that interface, inside `declare global` in a module, makes the lookup find your type, so the handler parameter is inferred with no cast."
```

```mistakes
- **Reading a custom payload from anything but `detail`.** The data that you pass lives in `event.detail`, not in top-level properties on the event. `event.id` is not where you put `id`.
- **Dispatching on a bare `EventTarget` and expecting typed handlers.** A plain `EventTarget` has no event map, so its listeners get the base `Event`, and you must cast. Dispatch on an element, and merge the event map for typing.
- **Forgetting `export {}` with `declare global`.** `declare global` works only inside a module. A file with no imports or exports is a script. Add `export {}` to make it a module, or the augmentation is error `TS2669`.
- **Replacing `HTMLElementEventMap` instead of merging into it.** You add one entry, and interface merging keeps all the built-in events. You never redefine the whole map.
```

## Practice

```task
id: ce-typed-detail
title: Build a typed CustomEvent
goal: |
  Work in `~/lab/typed-forms-and-events/events`. Write `made.ts` with an interface `Progress` that has `percent: number` and `label: string`. Build `new CustomEvent<Progress>("progress", { detail: { percent: 50, label: "half" } })` and store it in a `const madeEvent`. Read `madeEvent.detail.label` into a `const` annotated `string`, and log it.

  Name the event variable `madeEvent`, not `event`. `event` is a DOM global, and a `const` with that name in a script is error `TS2451`, cannot redeclare block-scoped variable.

  One check runs `tsc --noEmit made.ts`, which must report no errors, and looks for `CustomEvent<Progress>` in `made.ts`.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/events
hints:
  - 'Pass the detail type as the type parameter, as in `new CustomEvent<Progress>(...)`.'
  - 'The second argument is `{ detail: { percent: 50, label: "half" } }`.'
  - 'Call the variable `madeEvent`. `madeEvent.detail.label` is typed `string`.'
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
  Work in `~/lab/typed-forms-and-events/events`. Write `merge.ts` that declares an interface `RowDetail` with `index: number` and merges `rowselected: CustomEvent<RowDetail>` into `HTMLElementEventMap` with `declare global`. Then select a `<div>`, and attach a `rowselected` listener that logs the `detail.index` of the event, with no cast. Remember the `export {}`.

  Use a made-up event name such as `rowselected`. A built-in name such as `progress` is already in the map as a `ProgressEvent`, and merging a different type onto it is rejected with `TS2430`.

  One check runs `tsc --noEmit merge.ts`, which must report no errors. It also looks for `HTMLElementEventMap` in `merge.ts` and fails if it finds `as CustomEvent`.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/events
hints:
  - 'Wrap the interface merge in `declare global { interface HTMLElementEventMap { ... } }`.'
  - 'End the file with `export {}`, so that `declare global` is allowed.'
  - 'Inside the handler, `detail.index` on the event is typed `number`, with no `as` needed.'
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
