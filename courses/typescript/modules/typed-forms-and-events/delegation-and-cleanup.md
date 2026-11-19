---
id: delegation-and-cleanup
title: Delegation and cleanup
summary: "Two techniques turn a pile of listeners into something maintainable. Delegation uses the bubble phase to handle many children with one listener on their parent, and narrows `event.target` to find which child was hit. That means fewer listeners, and new children work with no extra wiring. Cleanup is the other half. A listener that you cannot remove is a memory leak, and removing one needs the exact function reference that you added, which rules out an inline arrow. This lesson writes a typed delegated handler, removes a listener by its named reference and ties a group of listeners to an `AbortController`, so that one `abort()` clears them all."
minutes: 25
objectives:
  - "Handle many child elements with one delegated listener on their parent"
  - "Find the clicked item by narrowing `event.target` and using `closest`"
  - "Remove a listener with the same function reference used to add it"
  - "Explain why an inline arrow handler cannot be removed"
  - "Tie listeners to an `AbortController` and remove them all with `abort`"
sources:
  - title: "MDN: Event Bubbling"
    url: https://developer.mozilla.org/en-US/docs/Learn_web_development/Core/Scripting/Event_bubbling
  - title: "MDN: AbortController"
    url: https://developer.mozilla.org/en-US/docs/Web/API/AbortController
  - title: "MDN: EventTarget.removeEventListener()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/EventTarget/removeEventListener
resources:
  - title: "MDN: Element.closest()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Element/closest
    kind: reference
    note: "How `closest` walks up from an element to the nearest ancestor that matches a selector, typed by the tag. A delegated handler uses it to find the clicked item from the element where the event started."
  - title: "MDN: AbortSignal"
    url: https://developer.mozilla.org/en-US/docs/Web/API/AbortSignal
    kind: reference
    note: "The signal that an `AbortController` exposes. Passed as the `signal` option, it removes a listener when the controller aborts."
---

## One listener for many children

Say you have a list of a hundred items, and each should respond to a click. You could attach a hundred listeners, or you could attach one to the `<ul>` that contains them and let the bubble phase bring the click of every item up to it. That is *event delegation*, and it works because a click on a child bubbles up through its ancestors, as the event model lesson showed. The one listener reads `event.target` to find out which child was clicked:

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

`tsc` prints nothing, and `echo` prints `exit 0`. Trace the types. `clickEvent.target` is `EventTarget | null`, so the handler narrows it with `instanceof HTMLElement`, and now `clicked` is an `HTMLElement`. But the click might have landed on something inside an `<li>`, such as a `<span>`, so `clicked.closest("li")` walks up to the nearest enclosing `<li>`. `closest("li")` is typed by the tag and returns `HTMLLIElement | null`, so the `if (item)` check is needed before `item.dataset.id` is reachable. The result is one typed handler that covers every item, and items added later need no new listener, because their clicks bubble to the same place. This is what the model of three phases gives you, and delegation is bubbling put to work.

```quiz
id: dc-delegation
question: "Why can one listener on a `<ul>` handle clicks on all its `<li>` children?"
options:
  - text: "Bubbling, because a click on a child travels up through its ancestors to the parent"
    correct: true
  - "Copying, because the DOM copies the listener onto every child"
  - "A special case, because `<ul>` listeners run for all descendants by design"
  - "Selection, because `querySelector` selects all the children at once"
explain: "Delegation relies on the bubble phase. The event travels up from the clicked child through the `<ul>`, so a single listener there hears the click of every descendant. `event.target`, once narrowed, tells you which child it was."
```

## Removing a listener needs the same reference

A listener that outlives the thing it was watching keeps that thing, and everything it closes over, alive in memory. So listeners must be removable, and `removeEventListener` has one strict rule. It removes a listener only when you pass the exact function reference that you added. That means the handler has to be a named function that you hold a reference to, not an inline arrow:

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

The count is `1`, not `2`. The first dispatch ran `onPing` and incremented the count. Then `removeEventListener("ping", onPing)` removed it by its reference, so the second dispatch found no listener and did nothing. This worked only because `onPing` is a named function passed to both `add` and `remove`. Had the handler been an inline `() => count++`, there would be no reference to pass to `removeEventListener`. Passing a fresh `() => count++` would remove nothing, because it is a different function object, even with identical code. A listener that cannot be removed is the classic DOM memory leak.

```quiz
id: dc-remove-reference
question: "What does `removeEventListener` need to remove a listener?"
options:
  - text: "The same function reference, because removal matches the listener by identity"
    correct: true
  - "Any function with the same body, because removal compares the code"
  - "The event name alone, because the handler is found from it"
  - "A `preventDefault` call, because that detaches the handler"
explain: "Removal is by reference identity. A named function held in a variable can be passed to both add and remove. A fresh arrow with the same code is a different object and removes nothing, which is why inline arrow handlers cannot be removed."
```

## AbortController for cleanup in bulk

Removing listeners one at a time, each by its own reference, gets tedious when a component sets up several. The modern answer is `AbortController`. Pass its `signal` as a listener option, and when you call `controller.abort()`, every listener tied to that signal is removed at once:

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

`tsc` prints nothing, and `echo` prints `exit 0`, so it type-checks. `{ signal: controller.signal }` is a valid listener option, in the same options object that carries `capture` and `once`. Both listeners are tied to the one signal, so the single `controller.abort()` removes both, with no need to hold a reference to each handler or match event names. This is the pattern to use in a component that adds several listeners and must remove them all together. Make one controller when you set up, and call `abort()` when you tear down. It also works with `fetch` and anything else that takes an `AbortSignal`, so one controller can cancel a whole unit of work.

```mistakes
- **Using an inline arrow as a handler that you later remove.** `addEventListener("click", () => ...)` gives you no reference to pass to `removeEventListener`. Use a named function, or tie it to an `AbortController`.
- **Expecting a fresh arrow with the same body to remove a listener.** Function identity is by object, not by source. Two `() => count++` arrows are different listeners.
- **Delegating but reading `event.currentTarget` to find the item.** `currentTarget` is the parent that you attached to. The clicked item comes from `event.target`, narrowed and passed through `closest`.
- **Leaving listeners attached when a component goes away.** A listener keeps its closure alive. Remove it by reference or abort its signal, or you leak memory.
```

## Practice

```task
id: dc-delegate
title: Write a typed delegated handler
goal: |
  Work in `~/lab/typed-forms-and-events/cleanup`. Write `menu.ts` that selects a `<ul>` and attaches one `click` listener. The listener narrows `event.target` to `HTMLElement`, finds the enclosing `<li>` with `closest("li")` and logs `item.dataset.action` inside the null check.

  One check runs `tsc --noEmit menu.ts`, which must report no errors, and looks for `closest("li")` in `menu.ts`.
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
  Work in `~/lab/typed-forms-and-events/cleanup`. Write `once.ts` that makes a `new EventTarget()` and adds a named handler for `"tick"` that increments a counter. Dispatch `"tick"` once, remove the handler by its reference, dispatch `"tick"` again and log the counter. The handler was removed after the first dispatch, so the counter is `1`.

  One check looks for `removeEventListener` in `once.ts` and runs `node once.ts`, which must print exactly:

  ```
  ticks: 1
  ```
setup: |
  mkdir -p /home/learner/lab/typed-forms-and-events/cleanup
hints:
  - 'Use a named `function onTick() { ... }`, so that you can pass it to both add and remove.'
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
