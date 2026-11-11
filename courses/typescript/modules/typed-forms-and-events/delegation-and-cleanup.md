---
id: delegation-and-cleanup
title: Delegation and cleanup
summary: "Two techniques turn a pile of listeners into something maintainable. Delegation uses the bubble phase to handle many children with one listener on their parent, narrowing `event.target` to find which child was hit — fewer listeners, and new children work with no extra wiring. Cleanup is the other half: a listener you cannot remove is a memory leak, and removing one needs the exact same function reference you added, which rules out an inline arrow. This lesson writes a typed delegated handler, removes a listener by its named reference, and ties a group of listeners to an `AbortController` so one `abort()` clears them all."
minutes: 25
objectives:
  - "Handle many child elements with one delegated listener on their parent"
  - "Find the clicked item by narrowing `event.target` and using `closest`"
  - "Remove a listener with the same function reference used to add it"
  - "Explain why an inline arrow handler cannot be removed"
  - "Tie listeners to an `AbortController` and remove them all with `abort`"
sources:
  - title: "MDN: Event bubbling and delegation"
    url: https://developer.mozilla.org/en-US/docs/Learn_web_development/Core/Scripting/Event_bubbling
  - title: "MDN: AbortController"
    url: https://developer.mozilla.org/en-US/docs/Web/API/AbortController
  - title: "MDN: EventTarget.removeEventListener()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/EventTarget/removeEventListener
resources:
  - title: "MDN: Element.closest()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Element/closest
    kind: reference
    note: "Walks up from an element to the nearest ancestor matching a selector, typed by the tag — how a delegated handler finds the item that was clicked from the element the event started on."
  - title: "MDN: AbortSignal"
    url: https://developer.mozilla.org/en-US/docs/Web/API/AbortSignal
    kind: reference
    note: "The signal an `AbortController` exposes; passed as the `signal` option, it removes a listener automatically when the controller aborts."
---

## One listener for many children

Say you have a list of a hundred items, and each should respond to a click. You could attach a hundred listeners — or you could attach one, to the `<ul>` that contains them, and let the bubble phase bring every item's click up to it. That is **event delegation**, and it works because, as the event-model lesson showed, a click on a child bubbles up through its ancestors. The one listener reads `event.target` to find out which child was actually clicked:

```console runnable
$ mkdir -p ~/lab/typed-forms-and-events/cleanup

$ cd ~/lab/typed-forms-and-events/cleanup

$ cat > delegation.ts <<'EOF'
const list = document.querySelector("ul")!
list.addEventListener("click", (clickEvent) => {
  const clicked = clickEvent.target
  if (clicked instanceof HTMLElement) {
    const item = clicked.closest("li")
    if (item) {
      console.log(item.dataset.id)
    }
  }
})
EOF

$ tsc --noEmit delegation.ts

$ echo "exit $?"
exit 0
```

Trace the types. `clickEvent.target` is `EventTarget | null`, so the handler narrows it with `instanceof HTMLElement` — now `clicked` is an `HTMLElement`. But the click might have landed on something *inside* an `<li>` (a `<span>`, say), so `clicked.closest("li")` walks up to the nearest enclosing `<li>`. `closest("li")` is typed by the tag: it returns `HTMLLIElement | null`, so the `if (item)` check is needed before `item.dataset.id` is reachable. The result is one typed handler that covers every item — and items added later need no new listener, because their clicks bubble to the same place. This is the payoff of the three-phase model: delegation is bubbling put to work.

```quiz
id: dc-delegation
question: "Why can one listener on a `<ul>` handle clicks on all its `<li>` children?"
options:
  - text: "A click on a child bubbles up through its ancestors, so the listener on the parent receives it"
    correct: true
  - "The DOM copies the listener onto every child automatically"
  - "`<ul>` listeners are special and run for all descendants by design"
  - "Because `querySelector` selects all the children at once"
explain: "Delegation relies on the bubble phase: the event travels up from the clicked child through the `<ul>`, so a single listener there hears every descendant's click. `event.target` (narrowed) tells you which child it was."
```

## Removing a listener needs the same reference

A listener that outlives the thing it was watching keeps that thing — and everything it closes over — alive in memory. So listeners must be removable, and `removeEventListener` has one strict rule: it only removes a listener you pass the **exact same function reference** that you added. That means the handler has to be a named function you hold a reference to, not an inline arrow:

```console runnable
$ cat > remove.ts <<'EOF'
const bus = new EventTarget()
let count = 0

function onPing() {
  count++
}

bus.addEventListener("ping", onPing)
bus.dispatchEvent(new Event("ping"))

bus.removeEventListener("ping", onPing)
bus.dispatchEvent(new Event("ping"))

console.log("count:", count)
EOF

$ node remove.ts
count: 1
```

The count is `1`, not `2`. The first dispatch ran `onPing` and incremented the count; then `removeEventListener("ping", onPing)` removed it by its reference, so the second dispatch found no listener and did nothing. This only worked because `onPing` is a named function passed to both `add` and `remove`. Had the handler been an inline `() => count++`, there would be no reference to pass to `removeEventListener`, and passing a *fresh* `() => count++` would remove nothing — a different function object, even with identical code. An un-removable listener is the classic DOM memory leak.

```quiz
id: dc-remove-reference
question: "What does `removeEventListener` need to remove a listener?"
options:
  - text: "The exact same function reference that was passed to `addEventListener`"
    correct: true
  - "Any function with the same body"
  - "Just the event name — the handler is found automatically"
  - "A call to `preventDefault` inside the handler"
explain: "Removal is by reference identity. A named function held in a variable can be passed to both add and remove. A fresh arrow with the same code is a different object and removes nothing — which is why inline arrow handlers cannot be removed."
```

## AbortController: cleanup in bulk

Removing listeners one at a time, each by its own reference, gets tedious when a component sets up several. The modern answer is `AbortController`: pass its `signal` as a listener option, and when you call `controller.abort()`, every listener tied to that signal is removed at once:

```console runnable
$ cat > abort.ts <<'EOF'
const button = document.querySelector("button")!

function onClick() {
  console.log("clicked")
}

const controller = new AbortController()
button.addEventListener("click", onClick, { signal: controller.signal })
button.addEventListener("pointermove", onClick, { signal: controller.signal })

controller.abort()
EOF

$ tsc --noEmit abort.ts

$ echo "exit $?"
exit 0
```

It type-checks: `{ signal: controller.signal }` is a valid listener option, the same options object that carries `capture` and `once`. Both listeners are tied to the one signal, so the single `controller.abort()` removes both — no need to hold a reference to each handler or match event names. This is the pattern to reach for in a component that adds several listeners and must tear them all down together: make one controller when you set up, call `abort()` when you tear down. It also composes with `fetch` and anything else that takes an `AbortSignal`, so one controller can cancel a whole unit of work.

```mistakes
- **Using an inline arrow as a handler you later remove.** `addEventListener("click", () => ...)` gives you no reference to pass to `removeEventListener`. Use a named function, or tie it to an `AbortController`.
- **Expecting a fresh arrow with the same body to remove a listener.** Function identity is by object, not by source. Two `() => count++` are different listeners.
- **Delegating but reading `event.currentTarget` to find the item.** `currentTarget` is the parent you attached to. The clicked item comes from `event.target`, narrowed and `closest`-ed.
- **Leaving listeners attached when a component goes away.** A listener keeps its closure alive. Remove it by reference or abort its signal, or you leak memory.
```

## Practice

```task
id: dc-delegate
title: Write a typed delegated handler
goal: |
  Work in `~/lab/typed-forms-and-events/cleanup`. Write `menu.ts` that selects a `<ul>`, attaches one `click` listener, narrows `event.target` to `HTMLElement`, finds the enclosing `<li>` with `closest("li")`, and — inside the null check — logs `item.dataset.action`. It must type-check with `tsc --noEmit menu.ts`.
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/cleanup
hints:
  - 'Narrow with `if (target instanceof HTMLElement)` before calling `closest`.'
  - '`closest("li")` returns `HTMLLIElement | null`, so check it before reading `.dataset`.'
  - '`item.dataset.action` reads the `data-action` attribute.'
checks:
  - name: It delegates with closest and type-checks
    run: cd /home/learner/lab/typed-forms-and-events/cleanup && tsc --noEmit menu.ts && grep -q 'closest("li")' menu.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/typed-forms-and-events/cleanup
  cat > menu.ts <<'EOF'
  const menu = document.querySelector("ul")!
  menu.addEventListener("click", (clickEvent) => {
    const clicked = clickEvent.target
    if (clicked instanceof HTMLElement) {
      const item = clicked.closest("li")
      if (item) {
        console.log(item.dataset.action)
      }
    }
  })
  EOF
  tsc --noEmit menu.ts && grep -q 'closest("li")' menu.ts && echo ok
```

```task
id: dc-remove
title: Remove a listener by reference
goal: |
  Still in `~/lab/typed-forms-and-events/cleanup`, write `once.ts` that makes a `new EventTarget()`, adds a named handler for `"tick"` that increments a counter, dispatches `"tick"` once, removes the handler by its reference, dispatches `"tick"` again, and logs the counter.

  Run it with `node once.ts`. Because the handler was removed after the first dispatch, the output must be exactly:

  ```
  ticks: 1
  ```
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/cleanup
hints:
  - 'Use a named `function onTick() { ... }` so you can pass it to both add and remove.'
  - 'Dispatch with `target.dispatchEvent(new Event("tick"))`.'
  - 'Remove with `target.removeEventListener("tick", onTick)` before the second dispatch.'
checks:
  - name: Removal by reference stops the second dispatch
    run: cd /home/learner/lab/typed-forms-and-events/cleanup && grep -q 'removeEventListener' once.ts && node once.ts
    expect: 'ticks: 1'
solution: |
  cd ~/lab/typed-forms-and-events/cleanup
  cat > once.ts <<'EOF'
  const target = new EventTarget()
  let ticks = 0

  function onTick() {
    ticks++
  }

  target.addEventListener("tick", onTick)
  target.dispatchEvent(new Event("tick"))

  target.removeEventListener("tick", onTick)
  target.dispatchEvent(new Event("tick"))

  console.log("ticks:", ticks)
  EOF
  node once.ts
```
