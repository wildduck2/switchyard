---
id: the-core-hooks
title: The core hooks
summary: "The hooks carry their own types, and most of the time the compiler works them out for you. `useState(0)` infers a number state and a correctly typed setter, and `useRef<HTMLInputElement>(null)` gives a nullable ref. `useEffect` wants a cleanup function or nothing, and `useReducer` ties a state to an action typed as a discriminated union, so a malformed `dispatch` is a compile error. This lesson reads the inferred type of each hook, shows where you must supply a type argument that the compiler cannot guess and watches a wrong `setState` and a wrong `dispatch` get caught."
minutes: 28
objectives:
  - "Read the tuple that `useState` infers, and supply a type argument when the initial value is too narrow"
  - "Type a DOM ref with `useRef<HTMLInputElement>(null)` and handle its nullability"
  - "Return a cleanup function from `useEffect` and know its type"
  - "Type `useReducer` with an action typed as a discriminated union"
  - "Watch the compiler reject a wrong `setState` value and a malformed `dispatch`"
sources:
  - title: "React docs: useState"
    url: https://react.dev/reference/react/useState
  - title: "React docs: useReducer"
    url: https://react.dev/reference/react/useReducer
  - title: "React docs: useRef"
    url: https://react.dev/reference/react/useRef
resources:
  - title: "React docs: useEffect"
    url: https://react.dev/reference/react/useEffect
    kind: docs
    note: "The effect hook and its cleanup function. `@types/react` types the callback as `EffectCallback`, a function that returns nothing or a cleanup function."
  - title: "React TypeScript Cheatsheet: Hooks"
    url: https://react-typescript-cheatsheet.netlify.app/docs/basic/getting-started/hooks
    kind: reference
    note: "The typing patterns for each hook in one place, with when inference is enough and when to pass a type argument."
---

## useState infers a tuple

`useState` returns a tuple of two elements, the current value and a setter. Its type comes straight from the initial value, and you rarely annotate it. Read what the compiler infers by emitting a declaration. The hook calls are at module scope here only so that the types land in the `.d.ts`. React would reject them at runtime, because hooks run only inside a component:

```console runnable
$ mkdir -p ~/lab/typing-react/hooks

$ cd ~/lab/typing-react/hooks

$ npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 && echo installed
installed
```

```console runnable
$ cat > statetype.ts <<'EOF'
import { useState, useRef } from "react"

const counter = useState(0)
const maybe = useState<string | null>(null)
const ref = useRef<HTMLInputElement>(null)
export { counter, maybe, ref }
EOF

$ tsc --declaration --emitDeclarationOnly --jsx react-jsx statetype.ts

$ cat statetype.d.ts
declare const counter: [number, import("react").Dispatch<import("react").SetStateAction<number>>];
declare const maybe: [string | null, import("react").Dispatch<import("react").SetStateAction<string | null>>];
declare const ref: import("react").RefObject<HTMLInputElement | null>;
export { counter, maybe, ref };
```

The install prints `installed`, and `tsc` prints nothing and writes `statetype.d.ts`. `counter` is `[number, Dispatch<SetStateAction<number>>]`, a number and a setter. The setter accepts a number, or a function from the old number to a new one, which is what `SetStateAction` encodes. The compiler read `number` from the initial `0`. `maybe` needed help, though. `useState(null)` alone would infer `null` and nothing else, so the state could never hold a string. Writing `useState<string | null>(null)` supplies the type argument that the initial value cannot imply. The rule is to let inference work when the initial value is representative and to pass a type argument when it is too narrow. That usually happens when the real state is `T | null` but you start at `null`.

```quiz
id: tr-hook-usestate-null
question: "Why write `useState<string | null>(null)` instead of `useState(null)`?"
options:
  - text: "To widen the state, because `useState(null)` infers the type `null`, which can never hold a string"
    correct: true
  - "To avoid a syntax error, because `useState(null)` does not parse"
  - "For speed, because the type argument makes the setter run faster"
  - "To allow `null`, because it is not a valid initial value without a type argument"
explain: "Inference reads the state type from the initial value. `null` on its own infers `null`, and no string can be assigned to that. When the real state is `string | null` but you start at `null`, supply the type argument so that the state can hold both."
```

## Refs and effects

`useRef<HTMLInputElement>(null)` is the standard way to hold a reference to a DOM node. Its type above is `RefObject<HTMLInputElement | null>`. It is nullable, because the ref is `null` until React attaches it to the rendered node. That `| null` is not something to assert away, and you check it before use. `useEffect` takes a function and a dependency array, and the function may return a *cleanup* function. The type of the cleanup is why you return `() => clearInterval(id)` and not the interval id itself:

```console runnable
$ cat > hooks.tsx <<'EOF'
import { useState, useRef, useEffect } from "react"

function Widget() {
  const [count, setCount] = useState(0)
  const [name, setName] = useState<string | null>(null)
  const inputRef = useRef<HTMLInputElement>(null)

  useEffect(() => {
    const id = setInterval(() => setCount((c) => c + 1), 1000)
    return () => clearInterval(id)
  }, [])

  return (
    <div>
      <input ref={inputRef} />
      <p>{name ?? "anon"}: {count}</p>
    </div>
  )
}
export { Widget }
EOF

$ tsc --noEmit --jsx react-jsx hooks.tsx && echo clean
clean
```

The effect returns `() => clearInterval(id)`, a function that React calls on cleanup. `setCount((c) => c + 1)` uses the updater form, where `c` is typed `number` from the state, so `c + 1` is checked. `name ?? "anon"` handles the `string | null` with the `??` operator from [[values-and-primitive-types]], so the render never puts a raw `null` where text is expected.

## A wrong setState is caught

Because the setter is typed to the state, giving it the wrong kind of value is a compile error. Without it, the mistake would put a string where your component expects a number:

```console runnable
$ cat > badhook.tsx <<'EOF'
import { useState } from "react"

function Counter() {
  const [count, setCount] = useState(0)
  setCount("three")
  return count
}
export { Counter }
EOF

$ tsc --noEmit --jsx react-jsx badhook.tsx
badhook.tsx(5,12): error TS2345: Argument of type 'string' is not assignable to parameter of type 'SetStateAction<number>'.
```

The error at `(5,12)`, the argument `"three"`, is `TS2345`, because `"three"` is not a `SetStateAction<number>`. The state was inferred as `number` from `useState(0)`, and the setter accepts only a number or an updater from number to number. The type flows from one `useState` call to every `setCount` in the component.

## useReducer ties state to a typed action

For state with several transitions, `useReducer` pairs a reducer `(state, action) => state` with a dispatch. Type the action as a discriminated union, the pattern from [[unions-and-literals]], and every `dispatch` is checked against it:

```console runnable
$ cat > reducer.ts <<'EOF'
import { useReducer } from "react"

type State = { count: number }
type Action =
  | { type: "increment" }
  | { type: "add"; by: number }
  | { type: "reset" }

function reducer(state: State, action: Action): State {
  switch (action.type) {
    case "increment":
      return { count: state.count + 1 }
    case "add":
      return { count: state.count + action.by }
    case "reset":
      return { count: 0 }
  }
}

const pair = useReducer(reducer, { count: 0 })
export { reducer, pair }
EOF

$ tsc --declaration --emitDeclarationOnly --jsx react-jsx reducer.ts

$ cat reducer.d.ts
type State = {
    count: number;
};
type Action = {
    type: "increment";
} | {
    type: "add";
    by: number;
} | {
    type: "reset";
};
declare function reducer(state: State, action: Action): State;
declare const pair: [{
    count: number;
}, import("react").ActionDispatch<[action: Action]>];
export { reducer, pair };
```

`pair` is the state and a dispatch, `[State, ActionDispatch<[action: Action]>]`. The declaration spells the state out as `{ count: number; }`, which is the same type as `State`. The dispatch accepts an `Action` and nothing else. Inside the reducer, each `case` narrows `action` by its `type`, so `action.by` is reachable only in the `"add"` branch, where it exists. Now watch `dispatch` reject a malformed action:

```console runnable
$ cat > baddispatch.ts <<'EOF'
import { useReducer } from "react"

type State = { count: number }
type Action = { type: "increment" } | { type: "add"; by: number }

function reducer(state: State, action: Action): State {
  return action.type === "add" ? { count: state.count + action.by } : { count: state.count + 1 }
}

const [state, dispatch] = useReducer(reducer, { count: 0 })
dispatch({ type: "add" })
dispatch({ type: "nope" })
export { state }
EOF

$ tsc --noEmit --jsx react-jsx baddispatch.ts
baddispatch.ts(11,10): error TS2345: Argument of type '{ type: "add"; }' is not assignable to parameter of type 'Action'.
  Property 'by' is missing in type '{ type: "add"; }' but required in type '{ type: "add"; by: number; }'.
baddispatch.ts(12,12): error TS2322: Type '"nope"' is not assignable to type '"add" | "increment"'.
```

Two mistakes give two errors. `dispatch({ type: "add" })` leaves out the required `by`, so the error at `(11,10)`, the object argument, is `TS2345`, and its second line names the missing property. `dispatch({ type: "nope" })` uses a `type` that is not in the union, so the error at `(12,12)`, the `type` property, is `TS2322`, and it lists the only valid tags. An action typed as a discriminated union turns `useReducer` into a small typed state machine where no invalid transition compiles.

```mistakes
- **`useState(null)` for a value that gets filled in later.** It infers `null`. Write `useState<Thing | null>(null)` so that the state can hold the real value.
- **Asserting a ref non-null instead of checking it.** `ref.current!` hides the real `null` before mount. Guard with `if (ref.current)`, because the type is `T | null` for a reason.
- **Returning the wrong thing from `useEffect`.** The effect returns a cleanup function or nothing, as in `return () => clearInterval(id)`. Returning the id, or `clearInterval` itself, is a `TS2345` error on the callback.
- **A plain string for the type of a reducer action.** Type the action as a discriminated union. A bare `string` lets any `dispatch` through and gives up every check that this hook can do.
```

## Practice

```task
id: tr-hook-usestate
title: Infer and widen state
goal: |
  Work in `~/lab/typing-react/corehooks`. Write `state.ts` that imports `useState`, with `const a = useState(0)` and `const b = useState<string | null>(null)`. A plain `.ts` file is fine, because the hooks are at module scope only so that you can read their types.

  One check runs `tsc --declaration --emitDeclarationOnly --jsx react-jsx state.ts` and looks for `a: [number` in `state.d.ts`. Another looks for `b: [string` there, the start of `[string | null`.
setup: |
  mkdir -p /home/learner/lab/typing-react/corehooks
  cd /home/learner/lab/typing-react/corehooks
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Pass the type argument on the nullable one, as in `useState<string | null>(null)`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly --jsx react-jsx state.ts`.'
  - 'Read `state.d.ts` and look for `[number,` and `[string | null,`.'
checks:
  - name: The number state is inferred
    run: cd /home/learner/lab/typing-react/corehooks && tsc --declaration --emitDeclarationOnly --jsx react-jsx state.ts && grep -qE 'a:[[:space:]]*\[number' state.d.ts && echo ok
    expect: ok
  - name: The nullable state is widened
    run: cd /home/learner/lab/typing-react/corehooks && grep -qE 'b:[[:space:]]*\[string' state.d.ts && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/typing-react/corehooks
  cd ~/lab/typing-react/corehooks
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > state.ts <<'EOF'
  import { useState } from "react"

  const a = useState(0)
  const b = useState<string | null>(null)
  export { a, b }
  EOF
  tsc --declaration --emitDeclarationOnly --jsx react-jsx state.ts
  cat state.d.ts
```

```task
id: tr-hook-reducer
title: A typed reducer rejects a bad action
goal: |
  Work in `~/lab/typing-react/corehooks`. Write `toggle.ts` with `type State = { on: boolean }` and the discriminated union `type Action = { type: "flip" } | { type: "set"; value: boolean }`. Add a `reducer(state, action)` that handles both and a `useReducer(reducer, { on: false })`. Then add a line that dispatches the invalid action `{ type: "explode" }`.

  The file is meant to fail the type check. One check runs `tsc --noEmit --jsx react-jsx toggle.ts` and looks for `TS2322` in its output.
setup: |
  mkdir -p /home/learner/lab/typing-react/corehooks
  cd /home/learner/lab/typing-react/corehooks
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Give `Action` two members with a shared `type` field.'
  - 'Destructure the hook, as in `const [s, dispatch] = useReducer(...)`.'
  - 'Dispatch `{ type: "explode" }`, and the check searches the `tsc ... 2>&1` output for `TS2322`.'
checks:
  - name: The invalid action is rejected
    run: cd /home/learner/lab/typing-react/corehooks && tsc --noEmit --jsx react-jsx toggle.ts 2>&1 | grep -q 'TS2322' && echo caught
    expect: caught
solution: |
  mkdir -p ~/lab/typing-react/corehooks
  cd ~/lab/typing-react/corehooks
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > toggle.ts <<'EOF'
  import { useReducer } from "react"

  type State = { on: boolean }
  type Action = { type: "flip" } | { type: "set"; value: boolean }

  function reducer(state: State, action: Action): State {
    switch (action.type) {
      case "flip":
        return { on: !state.on }
      case "set":
        return { on: action.value }
    }
  }

  const [s, dispatch] = useReducer(reducer, { on: false })
  dispatch({ type: "explode" })
  export { s }
  EOF
  tsc --noEmit --jsx react-jsx toggle.ts
```
