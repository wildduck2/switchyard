---
id: events-and-forms-in-react
title: Events and forms in React
summary: "React does not hand your event handlers the raw DOM events of [[the-dom-types]]; it wraps them in its own synthetic events, typed as `ChangeEvent`, `FormEvent`, `MouseEvent` and friends, each parameterised by the element they fire on. This lesson types a change handler, a submit handler and a click handler, reads `currentTarget` with its precise element type, lets an inline handler infer its event, and watches the compiler reject a handler wired to the wrong element — the mistake that would otherwise read a property that is not there."
minutes: 26
objectives:
  - "Type a React event handler with `ChangeEvent`, `FormEvent` or `MouseEvent` over its element"
  - "Read `currentTarget` with the element type baked into the event"
  - "Let an inline handler infer its event type from the JSX attribute"
  - "Call `e.preventDefault()` on a typed form submit"
  - "Watch the compiler reject a handler wired to the wrong element"
sources:
  - title: "React docs: Responding to events"
    url: https://react.dev/learn/responding-to-events
  - title: "React docs: <input>"
    url: https://react.dev/reference/react-dom/components/input
  - title: "TypeScript Handbook: JSX"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html
resources:
  - title: "React TypeScript Cheatsheet: Forms and events"
    url: https://react-typescript-cheatsheet.netlify.app/docs/basic/getting-started/forms_and_events
    kind: reference
    note: "The table of synthetic event types for each handler, and the inline-versus-extracted-handler inference difference this lesson shows."
  - title: "MDN: HTMLInputElement"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTMLInputElement
    kind: docs
    note: "The underlying DOM element a `ChangeEvent<HTMLInputElement>` wraps, where `value`, `checked` and the rest come from."
---

## React wraps events in synthetic events

When you handle an event in the DOM directly, you get a `MouseEvent` or an `Event`, as [[the-dom-types]] covered. React is different: it passes your handler a **synthetic event**, its own cross-browser wrapper, and `@types/react` gives those wrappers their own names — `ChangeEvent`, `FormEvent`, `MouseEvent`, `KeyboardEvent` — each generic over the element it fired on. Type a handler by naming the right wrapper and element:

```console runnable
$ mkdir -p ~/lab/typing-react/events

$ cd ~/lab/typing-react/events

$ npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 && echo installed
installed
```

```console runnable
$ cat > form.tsx <<'EOF'
import { useState } from "react"
import type { ChangeEvent, FormEvent, MouseEvent } from "react"

function LoginForm() {
  const [email, setEmail] = useState("")

  function handleChange(e: ChangeEvent<HTMLInputElement>) {
    setEmail(e.currentTarget.value)
  }

  function handleSubmit(e: FormEvent<HTMLFormElement>) {
    e.preventDefault()
    console.log(email)
  }

  function handleClick(e: MouseEvent<HTMLButtonElement>) {
    console.log(e.currentTarget.name)
  }

  return (
    <form onSubmit={handleSubmit}>
      <input value={email} onChange={handleChange} />
      <button name="go" onClick={handleClick}>Go</button>
    </form>
  )
}
export { LoginForm }
EOF

$ tsc --noEmit --jsx react-jsx form.tsx && echo clean
clean
```

Each handler names its event precisely. `handleChange` takes `ChangeEvent<HTMLInputElement>`, so `e.currentTarget` is an `HTMLInputElement` and `.value` is a `string`. `handleSubmit` takes `FormEvent<HTMLFormElement>` and calls `e.preventDefault()` to stop the page reloading. `handleClick` takes `MouseEvent<HTMLButtonElement>`, so `e.currentTarget.name` resolves to the button's `name`. The element type in the angle brackets is what makes `currentTarget` specific; get it right and every property off the target is checked.

```quiz
id: tr-event-synthetic
question: "What type annotation does a React `onChange` handler on an `<input>` take?"
options:
  - text: "`ChangeEvent<HTMLInputElement>` — React's synthetic change event, generic over the element"
    correct: true
  - "`Event`, the raw DOM event"
  - "`InputEvent`, with no element parameter"
  - "`any`, because React events are untyped"
explain: "React passes handlers synthetic events from `@types/react`, not raw DOM events. A change on an input is `ChangeEvent<HTMLInputElement>`; the element type parameter makes `e.currentTarget` an `HTMLInputElement` so `.value` is typed."
```

## currentTarget, and inferring the event inline

The element parameter is what gives `currentTarget` its type, so `e.currentTarget.value` on a `ChangeEvent<HTMLInputElement>` is a checked `string`. You do not always have to write the event type, though — when the handler is written **inline** in the JSX, React infers it from the attribute, because `onChange` already knows it passes a `ChangeEvent<HTMLInputElement>`:

```console runnable
$ cat > inline.tsx <<'EOF'
import { useState } from "react"

function Field() {
  const [text, setText] = useState("")
  return (
    <input
      value={text}
      onChange={(e) => setText(e.currentTarget.value)}
    />
  )
}
export { Field }
EOF

$ tsc --noEmit --jsx react-jsx inline.tsx && echo clean
clean
```

No annotation on `e`, yet `e.currentTarget.value` is a typed `string` — the `onChange` attribute's type flowed into the arrow. This is the contextual typing of [[functions-as-types]]: **an inline handler infers its event; an extracted named handler must annotate it**, because a standalone function has no JSX attribute to read the type from. Inline handlers are the common case and need no types; reach for an explicit `ChangeEvent<...>` only when you pull the handler out into its own function.

## The compiler rejects a handler on the wrong element

The element parameter is not decoration — wire a handler built for one element to an attribute that fires a different event, and the types clash. Here a change handler for an input is passed to a form's `onSubmit`:

```console runnable
$ cat > badform.tsx <<'EOF'
import type { ChangeEvent } from "react"

function handleChange(e: ChangeEvent<HTMLInputElement>) {
  console.log(e.currentTarget.value)
}

const form = <form onSubmit={handleChange}><input /></form>
export { form }
EOF

$ tsc --noEmit --jsx react-jsx badform.tsx
badform.tsx(7,20): error TS2322: Type '(e: ChangeEvent<HTMLInputElement, Element>) => void' is not assignable to type 'SubmitEventHandler<HTMLFormElement>'.
  Types of parameters 'e' and 'event' are incompatible.
    Type 'SubmitEvent<HTMLFormElement>' is not assignable to type 'ChangeEvent<HTMLInputElement, Element>'.
      Types of property 'target' are incompatible.
        Type 'EventTarget & HTMLFormElement' is not assignable to type 'EventTarget & HTMLInputElement'.
          Type 'EventTarget & HTMLFormElement' is missing the following properties from type 'HTMLInputElement': accept, align, alt, capture, and 51 more.
```

`TS2322`, and the chain reads top-down: a `ChangeEvent<HTMLInputElement>` handler cannot be a `SubmitEventHandler<HTMLFormElement>`, because the form element it would receive is missing all the input-only properties (`accept`, `align`, and dozens more). The fix is to type the handler for the element it actually serves — `FormEvent<HTMLFormElement>` for `onSubmit`. The element parameter turns "handler attached to the wrong thing" into a compile error.

```mistakes
- **Reaching for the raw DOM `Event` types.** A React handler gets a *synthetic* event — `ChangeEvent`, `FormEvent`, `MouseEvent` from `react`, not the globals. The raw DOM events are for `addEventListener`, not JSX attributes.
- **Annotating an inline handler.** `onChange={(e: ChangeEvent<HTMLInputElement>) => ...}` repeats what React already infers. Leave inline handlers unannotated; annotate only extracted ones.
- **Using `e.target` where you mean `e.currentTarget`.** `currentTarget` is typed to the element the handler is on; `target` is widened (it can be a descendant) and often needs a cast. Prefer `currentTarget`.
- **Forgetting `e.preventDefault()` on a submit.** Without it the form reloads the page. It is a method on the typed `FormEvent`, so the call itself is checked.
```

## Practice

```task
id: tr-event-handlers
title: Type a change and a submit handler
goal: |
  Work in `~/lab/typing-react/handlers`. Write `search.tsx` with a component `Search` holding a `useState("")`, an extracted `handleChange(e: ChangeEvent<HTMLInputElement>)` that sets state from `e.currentTarget.value`, and an extracted `handleSubmit(e: FormEvent<HTMLFormElement>)` that calls `e.preventDefault()`. Wire them to an `<input>`'s `onChange` and a `<form>`'s `onSubmit`.

  Confirm it type-checks.
setup: |
  mkdir -p /home/learner/lab/typing-react/handlers
  cd /home/learner/lab/typing-react/handlers
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Import `ChangeEvent` and `FormEvent` as types from `react`.'
  - 'Read the value with `e.currentTarget.value`.'
  - 'Check with `tsc --noEmit --jsx react-jsx search.tsx`.'
checks:
  - name: The handlers type-check
    run: cd /home/learner/lab/typing-react/handlers && tsc --noEmit --jsx react-jsx search.tsx && echo clean
    expect: clean
  - name: It uses the synthetic event types
    run: cd /home/learner/lab/typing-react/handlers && grep -q 'ChangeEvent<HTMLInputElement>' search.tsx && grep -q 'FormEvent<HTMLFormElement>' search.tsx && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/typing-react/handlers
  cd ~/lab/typing-react/handlers
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > search.tsx <<'EOF'
  import { useState } from "react"
  import type { ChangeEvent, FormEvent } from "react"

  function Search() {
    const [query, setQuery] = useState("")

    function handleChange(e: ChangeEvent<HTMLInputElement>) {
      setQuery(e.currentTarget.value)
    }

    function handleSubmit(e: FormEvent<HTMLFormElement>) {
      e.preventDefault()
      console.log(query)
    }

    return (
      <form onSubmit={handleSubmit}>
        <input value={query} onChange={handleChange} />
      </form>
    )
  }
  export { Search }
  EOF
  tsc --noEmit --jsx react-jsx search.tsx && echo clean
```

```task
id: tr-event-wrong-element
title: Catch a handler on the wrong element
goal: |
  Still in `~/lab/typing-react/handlers`, write `wrong.tsx` with an extracted handler `onClick(e: MouseEvent<HTMLButtonElement>)` and pass it to an `<input>`'s `onChange`: `<input onChange={onClick} />`. Confirm the compiler rejects the mismatch with `TS2322`.
setup: |
  mkdir -p /home/learner/lab/typing-react/handlers
  cd /home/learner/lab/typing-react/handlers
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Import `MouseEvent` as a type from `react` (not the DOM global).'
  - 'Wire a button-click handler to an input `onChange`.'
  - 'Check `tsc ... 2>&1` for `TS2322`.'
checks:
  - name: The mismatched handler is rejected
    run: cd /home/learner/lab/typing-react/handlers && tsc --noEmit --jsx react-jsx wrong.tsx 2>&1 | grep -q 'TS2322' && echo caught
    expect: caught
solution: |
  mkdir -p ~/lab/typing-react/handlers
  cd ~/lab/typing-react/handlers
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > wrong.tsx <<'EOF'
  import type { MouseEvent } from "react"

  function onClick(e: MouseEvent<HTMLButtonElement>) {
    console.log(e.currentTarget.name)
  }

  const field = <input onChange={onClick} />
  export { field }
  EOF
  tsc --noEmit --jsx react-jsx wrong.tsx
```
