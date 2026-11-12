---
id: custom-and-context-hooks
title: Custom and context hooks
summary: "A custom hook is a function that calls other hooks, and the compiler types it from what it returns — with `as const` turning a returned pair into a fixed `readonly` tuple so the two elements keep their own types. Context is the other half: `createContext<T | null>(null)` gives a typed context whose value is nullable until a provider supplies it, and a small `useContext` wrapper that throws on `null` hands the rest of your app a non-null value. This lesson types both, and watches the compiler force the null check that makes a context safe to use."
minutes: 26
objectives:
  - "Write a custom hook and read its inferred return type"
  - "Return a fixed tuple from a hook with `as const`"
  - "Create a typed context with `createContext<T | null>(null)`"
  - "Wrap `useContext` in a hook that narrows away the `null`"
  - "Watch the compiler reject using a context value without the null check"
sources:
  - title: "React docs: Reusing logic with custom Hooks"
    url: https://react.dev/learn/reusing-logic-with-custom-hooks
  - title: "React docs: useContext"
    url: https://react.dev/reference/react/useContext
  - title: "React docs: createContext"
    url: https://react.dev/reference/react/createContext
resources:
  - title: "React TypeScript Cheatsheet: Context"
    url: https://react-typescript-cheatsheet.netlify.app/docs/basic/getting-started/context
    kind: reference
    note: "The null-default-plus-wrapper pattern for a typed context, which this lesson follows, with the alternatives laid out."
  - title: "TypeScript Handbook: const assertions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html#const-assertions
    kind: docs
    note: "The `as const` rule that keeps a returned pair a fixed `readonly` tuple instead of a widened array."
---

## A custom hook is typed by what it returns

A custom hook is just a function whose name starts with `use` and which calls other hooks. There is no special type for it — the compiler infers its type from its body and its return, exactly like any function. The one subtlety is *how you return more than one value*. Return a bare array and the compiler widens it to a union array; add `as const` and it stays a fixed tuple, each slot keeping its own type:

```console runnable
$ mkdir -p ~/lab/typing-react/customhooks

$ cd ~/lab/typing-react/customhooks

$ npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 && echo installed
installed
```

```console runnable
$ cat > customhook.ts <<'EOF'
import { useState, useCallback } from "react"

function useToggle(initial: boolean) {
  const [on, setOn] = useState(initial)
  const toggle = useCallback(() => setOn((v) => !v), [])
  return [on, toggle] as const
}

const result = useToggle(false)
export { useToggle, result }
EOF

$ tsc --declaration --emitDeclarationOnly --jsx react-jsx customhook.ts

$ cat customhook.d.ts
declare function useToggle(initial: boolean): readonly [boolean, () => void];
declare const result: readonly [boolean, () => void];
export { useToggle, result };
```

`useToggle` returns `readonly [boolean, () => void]` — a two-element tuple: the current flag, and a function that flips it. That is what the caller wants, so they can destructure `const [on, toggle] = useToggle(false)` and have `on` typed `boolean` and `toggle` typed `() => void`. Without `as const`, `[on, toggle]` would widen to `(boolean | (() => void))[]` — an array where each element is *either* type, and destructuring would give you the useless union on both. The `as const` from [[variables-and-operators]] is what makes a returned pair behave like `useState`'s tuple. Return an *object* instead (`{ on, toggle }`) and you get named fields with their own types for free — either shape is fine; the tuple just needs the `as const`.

```quiz
id: tr-custom-asconst
question: "Why does a custom hook that returns `[value, setter]` add `as const`?"
options:
  - text: "Without it the array widens to `(A | B)[]`; `as const` keeps it a fixed tuple so each slot keeps its own type"
    correct: true
  - "`as const` makes the hook run only once"
  - "It is required syntax for any hook"
  - "It converts the array to an object"
explain: "A plain returned array is inferred as an array of the union of its element types, so destructuring gives the union on every slot. `as const` makes it a `readonly` tuple, so slot 0 is the value's type and slot 1 is the setter's — the shape `useState` returns. Returning an object avoids the issue a different way."
```

## A typed context, nullable by default

Context lets a value reach deep into the tree without being passed through every component. Typing it has one wrinkle: a context needs a *default*, but often there is no sensible value until a provider mounts. The standard answer is to type the context as `T | null` and default it to `null`:

```console runnable
$ cat > context.tsx <<'EOF'
import { createContext, useContext } from "react"

type Theme = { color: string; toggle: () => void }

const ThemeContext = createContext<Theme | null>(null)

function useTheme(): Theme {
  const theme = useContext(ThemeContext)
  if (theme === null) {
    throw new Error("useTheme must be used inside a ThemeProvider")
  }
  return theme
}
export { ThemeContext, useTheme }
EOF

$ tsc --declaration --emitDeclarationOnly --jsx react-jsx context.tsx

$ cat context.d.ts
type Theme = {
    color: string;
    toggle: () => void;
};
declare const ThemeContext: import("react").Context<Theme | null>;
declare function useTheme(): Theme;
export { ThemeContext, useTheme };
```

`ThemeContext` is `Context<Theme | null>` — its value is `Theme` once a provider supplies one, or `null` before that. Rather than make every consumer check for `null`, you write a small custom hook, `useTheme`, that does the check once: it reads the context, throws if it is `null` (which means someone forgot the provider), and otherwise returns a `Theme`. Read its declared type — `useTheme(): Theme`, with the `null` gone. Every component calls `useTheme()` and gets a guaranteed `Theme`; the nullability is handled in exactly one place.

## The compiler forces the null check

The reason to wrap `useContext` is that the compiler will not let you skip the check. Read the raw context value and touch a property, and the `| null` stops you — the narrowing lesson [[narrowing]] in action:

```console runnable
$ cat > badcontext.tsx <<'EOF'
import { createContext, useContext } from "react"

type Theme = { color: string }

const ThemeContext = createContext<Theme | null>(null)

function Swatch() {
  const theme = useContext(ThemeContext)
  return <span>{theme.color}</span>
}
export { Swatch }
EOF

$ tsc --noEmit --jsx react-jsx badcontext.tsx
badcontext.tsx(9,17): error TS18047: 'theme' is possibly 'null'.
```

`TS18047` — `theme` is `Theme | null`, and reading `.color` on a possible `null` is exactly the runtime crash strict null checking exists to prevent. The fix is not `theme!` to assert the `null` away; it is the `useTheme` wrapper above, which checks once and hands back a non-null value. That is the whole payoff of the `T | null` context pattern: the type makes "did you wrap this in a provider?" a question the compiler asks for you.

```mistakes
- **Returning a bare array from a hook.** `return [a, b]` widens to `(A | B)[]`. Add `as const`, or return an object with named fields.
- **Defaulting a context to a fake object.** `createContext<Theme>({} as Theme)` hides the missing-provider bug behind an empty object. Default to `null` and check for it in a wrapper.
- **Asserting the context non-null at every call.** `useContext(Ctx)!` repeats the lie everywhere. Narrow once in a `useX` hook that throws on `null`.
- **Naming a context value something React already owns.** Keep hook and context names your own (`ThemeContext`, `useTheme`); a top-level `Event` or `Node` collides with a DOM global.
```

## Practice

```task
id: tr-custom-hook
title: Write a custom hook with a tuple return
goal: |
  Work in `~/lab/typing-react/ctx`. Write `useCounter.ts` exporting a hook `useCounter(start: number)` that holds a `useState(start)` and returns `[count, increment] as const`, where `increment` is a `() => void` that bumps the count. Emit a declaration and confirm the return type is `readonly [number, () => void]`.
setup: |
  mkdir -p /home/learner/lab/typing-react/ctx
  cd /home/learner/lab/typing-react/ctx
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Return `[count, increment] as const`.'
  - 'Make `increment` call `setCount((c) => c + 1)`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly --jsx react-jsx useCounter.ts`.'
checks:
  - name: The hook returns a fixed readonly tuple
    run: cd /home/learner/lab/typing-react/ctx && tsc --declaration --emitDeclarationOnly --jsx react-jsx useCounter.ts && grep -qE 'readonly \[number, \(\) => void\]' useCounter.d.ts && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/typing-react/ctx
  cd ~/lab/typing-react/ctx
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > useCounter.ts <<'EOF'
  import { useState, useCallback } from "react"

  function useCounter(start: number) {
    const [count, setCount] = useState(start)
    const increment = useCallback(() => setCount((c) => c + 1), [])
    return [count, increment] as const
  }
  export { useCounter }
  EOF
  tsc --declaration --emitDeclarationOnly --jsx react-jsx useCounter.ts
  cat useCounter.d.ts
```

```task
id: tr-custom-context
title: A typed context forces the null check
goal: |
  Still in `~/lab/typing-react/ctx`, write `user.tsx` with `type User = { name: string }`, a `const UserContext = createContext<User | null>(null)`, and a component `Name()` that reads `useContext(UserContext)` and returns `<span>{user.name}</span>` **without** a null check. Confirm the compiler rejects it with `TS18047`.
setup: |
  mkdir -p /home/learner/lab/typing-react/ctx
  cd /home/learner/lab/typing-react/ctx
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Type the context `createContext<User | null>(null)`.'
  - 'Read `user.name` directly, with no `if (user)` guard.'
  - 'Check `tsc ... 2>&1` for `TS18047`.'
checks:
  - name: Using a nullable context value without a check is rejected
    run: cd /home/learner/lab/typing-react/ctx && tsc --noEmit --jsx react-jsx user.tsx 2>&1 | grep -q 'TS18047' && echo caught
    expect: caught
solution: |
  mkdir -p ~/lab/typing-react/ctx
  cd ~/lab/typing-react/ctx
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > user.tsx <<'EOF'
  import { createContext, useContext } from "react"

  type User = { name: string }

  const UserContext = createContext<User | null>(null)

  function Name() {
    const user = useContext(UserContext)
    return <span>{user.name}</span>
  }
  export { UserContext, Name }
  EOF
  tsc --noEmit --jsx react-jsx user.tsx
```
