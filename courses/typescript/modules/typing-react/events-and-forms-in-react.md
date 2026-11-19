---
id: events-and-forms-in-react
title: Events and forms in React
summary: "React does not hand your event handlers the raw DOM events of [[the-dom-types]]. It wraps them in its own synthetic events, typed as `ChangeEvent`, `SubmitEvent`, `MouseEvent` and the like, each with a type parameter for the element that they fire on. This lesson types a change handler, a submit handler and a click handler, and reads `currentTarget` with its precise element type. It lets an inline handler infer its event and watches the compiler reject a handler wired to the wrong element, a mistake that would otherwise read a property that is not there."
minutes: 26
objectives:
  - "Type a React event handler with `ChangeEvent`, `SubmitEvent` or `MouseEvent` over its element"
  - "Read `currentTarget` with the element type baked into the event"
  - "Let an inline handler infer its event type from the JSX attribute"
  - "Call `e.preventDefault()` on a typed form submit"
  - "Watch the compiler reject a handler wired to the wrong element"
sources:
  - title: "React docs: Responding to Events"
    url: https://react.dev/learn/responding-to-events
  - title: "React docs: <input>"
    url: https://react.dev/reference/react-dom/components/input
  - title: "TypeScript Handbook: JSX"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html
resources:
  - title: "React TypeScript Cheatsheet: Forms and Events"
    url: https://react-typescript-cheatsheet.netlify.app/docs/basic/getting-started/forms_and_events
    kind: reference
    note: "The synthetic event type for each handler, and the difference in inference between inline and extracted handlers that this lesson shows."
  - title: "MDN: HTMLInputElement"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTMLInputElement
    kind: docs
    note: "The DOM element that a `ChangeEvent<HTMLInputElement>` wraps, where `value`, `checked` and the rest come from."
---

## React wraps events in synthetic events

When you handle an event in the DOM directly, you get a `MouseEvent` or an `Event`, as [[the-dom-types]] covers. React is different. It passes your handler a *synthetic event*, its own wrapper that behaves the same in every browser. `@types/react` gives those wrappers their own names, such as `ChangeEvent`, `SubmitEvent`, `MouseEvent` and `KeyboardEvent`, each generic over the element that it fired on. Type a handler by naming the right wrapper and element:

```console runnable
$ mkdir -p ~/lab/typing-react/events

$ cd ~/lab/typing-react/events

$ npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 && echo installed
installed
```

```console runnable
$ cat > form.tsx <<'EOF'
import { useState } from "react"
import type { ChangeEvent, SubmitEvent, MouseEvent } from "react"

function LoginForm() {
  const [email, setEmail] = useState("")

  function handleChange(e: ChangeEvent<HTMLInputElement>) {
    setEmail(e.currentTarget.value)
  }

  function handleSubmit(e: SubmitEvent<HTMLFormElement>) {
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

Each handler names its event precisely. `handleChange` takes `ChangeEvent<HTMLInputElement>`, so `e.currentTarget` is an `HTMLInputElement`, and `.value` is a `string`. `handleSubmit` takes `SubmitEvent<HTMLFormElement>` and calls `e.preventDefault()` to stop the page from reloading. `handleClick` takes `MouseEvent<HTMLButtonElement>`, so `e.currentTarget.name` resolves to the `name` of the button. The element type in the angle brackets is what makes `currentTarget` specific. Get it right, and every property that you read from the target is checked.

Older code and guides type a submit handler as `FormEvent<HTMLFormElement>`. It still compiles, but `@types/react` 19.3 marks `FormEvent` as deprecated and types `onSubmit` with `SubmitEvent`, which also gives you the `submitter` property, the button that sent the form.

```quiz
id: tr-event-synthetic
question: "What type annotation does a React `onChange` handler on an `<input>` take?"
options:
  - text: "`ChangeEvent<HTMLInputElement>`, because React passes a synthetic change event that is generic over the element"
    correct: true
  - "`Event`, because React passes the raw DOM event"
  - "`InputEvent`, because inputs fire input events with no element parameter"
  - "`any`, because React events are untyped"
explain: "React passes handlers synthetic events from `@types/react`, not raw DOM events. A change on an input is `ChangeEvent<HTMLInputElement>`, and the element type parameter makes `e.currentTarget` an `HTMLInputElement`, so `.value` is typed."
```

## currentTarget, and inferring the event inline

The element parameter is what gives `currentTarget` its type, so `e.currentTarget.value` on a `ChangeEvent<HTMLInputElement>` is a checked `string`. You do not always have to write the event type, though. When you write the handler inline in the JSX, the compiler infers it from the attribute, because the type of `onChange` on an `<input>` already says that it passes a `ChangeEvent<HTMLInputElement>`:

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

There is no annotation on `e`, and `e.currentTarget.value` is still a typed `string`, because the type of the `onChange` attribute flowed into the arrow. This is the contextual typing of [[functions-as-types]]. An inline handler infers its event, and an extracted named handler must annotate it, because a standalone function has no JSX attribute to read the type from. Inline handlers are the common case and need no types. Write an explicit `ChangeEvent<...>` only when you pull the handler out into its own function.

## The compiler rejects a handler on the wrong element

The element parameter matters. Wire a handler built for one element to an attribute that fires a different event, and the types clash. Here a change handler for an input is passed to the `onSubmit` of a form:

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

The error at `(7,20)`, the attribute `onSubmit`, is `TS2322`, and the chain reads from the top down. A handler for `ChangeEvent<HTMLInputElement>` cannot be a `SubmitEventHandler<HTMLFormElement>`. The message prints the handler type as `ChangeEvent<HTMLInputElement, Element>`, because `ChangeEvent` takes a second type parameter for the target, which defaults to `Element`. The two events disagree on `target`, and the form element that the handler would receive is missing the properties that only an input has, such as `accept` and `align`, 55 in all. The fix is to type the handler for the element that it serves, `SubmitEvent<HTMLFormElement>` for `onSubmit`. The element parameter turns a handler attached to the wrong element into a compile error.

```mistakes
- **Using the raw DOM `Event` types.** A React handler gets a synthetic event, such as `ChangeEvent`, `SubmitEvent` or `MouseEvent` from `react`, not the globals. The raw DOM events are for `addEventListener`, not for JSX attributes.
- **Annotating an inline handler.** `onChange={(e: ChangeEvent<HTMLInputElement>) => ...}` repeats what the compiler already infers. Leave inline handlers unannotated, and annotate only extracted ones.
- **Using `e.target` where you mean `e.currentTarget`.** `currentTarget` is typed to the element that the handler is on. `target` is the element where the event started, which can be a descendant, so most React events type it as a plain `EventTarget`. Prefer `currentTarget`.
- **Forgetting `e.preventDefault()` on a submit.** Without it, the form reloads the page. It is a method on the typed `SubmitEvent`, so the call itself is checked.
```

## Practice

```task
id: tr-event-handlers
title: Type a change and a submit handler
goal: |
  Work in `~/lab/typing-react/handlers`. Write `search.tsx` with a component `Search` that holds a `useState("")`. Give it an extracted `handleChange(e: ChangeEvent<HTMLInputElement>)` that sets the state from `e.currentTarget.value`, and an extracted `handleSubmit(e: SubmitEvent<HTMLFormElement>)` that calls `e.preventDefault()`. Wire them to the `onChange` of an `<input>` and the `onSubmit` of a `<form>`.

  One check runs `tsc --noEmit --jsx react-jsx search.tsx`, which must report no errors. Another looks for `ChangeEvent<HTMLInputElement>` and `SubmitEvent<HTMLFormElement>` in `search.tsx`.
setup: |
  mkdir -p /home/learner/lab/typing-react/handlers
  cd /home/learner/lab/typing-react/handlers
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Import `ChangeEvent` and `SubmitEvent` as types from `react`.'
  - 'Read the value with `e.currentTarget.value`.'
  - 'Check with `tsc --noEmit --jsx react-jsx search.tsx`.'
checks:
  - name: The handlers type-check
    run: cd /home/learner/lab/typing-react/handlers && tsc --noEmit --jsx react-jsx search.tsx && echo clean
    expect: clean
  - name: It uses the synthetic event types
    run: cd /home/learner/lab/typing-react/handlers && grep -q 'ChangeEvent<HTMLInputElement>' search.tsx && grep -q 'SubmitEvent<HTMLFormElement>' search.tsx && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/typing-react/handlers
  cd ~/lab/typing-react/handlers
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > search.tsx <<'EOF'
  import { useState } from "react"
  import type { ChangeEvent, SubmitEvent } from "react"

  function Search() {
    const [query, setQuery] = useState("")

    function handleChange(e: ChangeEvent<HTMLInputElement>) {
      setQuery(e.currentTarget.value)
    }

    function handleSubmit(e: SubmitEvent<HTMLFormElement>) {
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
  Work in `~/lab/typing-react/handlers`. Write `wrong.tsx` with an extracted handler `onClick(e: MouseEvent<HTMLButtonElement>)`, and pass it to the `onChange` of an `<input>`, as `<input onChange={onClick} />`.

  The file is meant to fail the type check. One check runs `tsc --noEmit --jsx react-jsx wrong.tsx` and looks for `TS2322` in its output.
setup: |
  mkdir -p /home/learner/lab/typing-react/handlers
  cd /home/learner/lab/typing-react/handlers
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Import `MouseEvent` as a type from `react`, not the DOM global.'
  - 'Wire a click handler for a button to the `onChange` of an input.'
  - 'The check searches the `tsc ... 2>&1` output for `TS2322`.'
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
