---
id: custom-and-context-hooks
title: Custom and context hooks
summary: "A custom hook is a function that calls other hooks, and the compiler types it from what it returns. `as const` turns a returned pair into a fixed `readonly` tuple, so the two elements keep their own types. Context is the other half. `createContext<T | null>(null)` gives a typed context whose value is nullable until a provider supplies it, and a small `useContext` wrapper that throws on `null` hands the rest of your app a non-null value. This lesson types both and watches the compiler force the null check that makes a context safe to use."
minutes: 26
objectives:
  - "Write a custom hook and read its inferred return type"
  - "Return a fixed tuple from a hook with `as const`"
  - "Create a typed context with `createContext<T | null>(null)`"
  - "Wrap `useContext` in a hook that narrows away the `null`"
  - "Watch the compiler reject using a context value without the null check"
sources:
  - title: "React docs: Reusing Logic with Custom Hooks"
    url: https://react.dev/learn/reusing-logic-with-custom-hooks
  - title: "React docs: useContext"
    url: https://react.dev/reference/react/useContext
  - title: "React docs: createContext"
    url: https://react.dev/reference/react/createContext
resources:
  - title: "React TypeScript Cheatsheet: Context"
    url: https://react-typescript-cheatsheet.netlify.app/docs/basic/getting-started/context
    kind: reference
    note: "The pattern of a `null` default with a wrapper hook for a typed context, which this lesson follows, with the alternatives laid out."
  - title: "TypeScript 3.4 Release Notes: const assertions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html#const-assertions
    kind: docs
    note: "The `as const` rule that keeps a returned pair a fixed `readonly` tuple instead of a widened array."
---

## A custom hook is typed by what it returns

A custom hook is a function whose name starts with `use` and that calls other hooks. There is no special type for it, and the compiler infers its type from its body and its return, like any function. The one detail is how you return more than one value. Return a bare array, and the compiler widens it to an array of a union. Add `as const`, and it stays a fixed tuple, with each slot keeping its own type:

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

The install prints `installed`, and `tsc` prints nothing and writes `customhook.d.ts`. `useToggle` returns `readonly [boolean, () => void]`, a tuple of two elements, the current flag and a function that switches it. That is what the caller wants. They can destructure `const [on, toggle] = useToggle(false)` and have `on` typed `boolean` and `toggle` typed `() => void`. Without `as const`, `[on, toggle]` would widen to `(boolean | (() => void))[]`, an array where each element can be either type, and destructuring would give you the useless union on both. `as const`, which [[variables-and-operators]] covers, is what makes a returned pair behave like the tuple from `useState`. Return an object instead, such as `{ on, toggle }`, and you get named fields with their own types at no cost. Either shape is fine, and the tuple only needs the `as const`.

```quiz
id: tr-custom-asconst
question: "Why does a custom hook that returns `[value, setter]` add `as const`?"
options:
  - text: "To keep a fixed tuple, because without it the array widens to `(A | B)[]`"
    correct: true
  - "To run the hook once, because `as const` freezes its result"
  - "To satisfy the syntax, because every hook needs it"
  - "To return an object, because `as const` converts the array"
explain: "A plain returned array is inferred as an array of the union of its element types, so destructuring gives the union on every slot. `as const` makes it a `readonly` tuple, so slot 0 has the type of the value and slot 1 the type of the setter, the shape that `useState` returns. Returning an object avoids the issue in a different way."
```

## A typed context, nullable by default

Context lets a value reach deep into the tree without being passed through every component. Typing it has one complication. A context needs a default, but often there is no sensible value until a provider mounts. The standard answer is to type the context as `T | null` and default it to `null`:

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

`ThemeContext` is `Context<Theme | null>`. Its value is a `Theme` once a provider supplies one, or `null` before that. Rather than make every component that reads it check for `null`, you write a small custom hook, `useTheme`, that does the check once. It reads the context, throws if the value is `null`, which means someone forgot the provider, and otherwise returns a `Theme`. Its declared type is `useTheme(): Theme`, with the `null` gone. Every component calls `useTheme()` and gets a guaranteed `Theme`, and the nullability is handled in one place.

## The compiler forces the null check

The reason to wrap `useContext` is that the compiler does not let you skip the check. Read the raw context value and use a property, and the `| null` stops you. [[narrowing]] covers the checks that remove it:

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

The error at `(9,17)`, the name `theme`, is `TS18047`. `theme` is `Theme | null`, and reading `.color` on a possible `null` is the runtime crash that strict null checking exists to prevent. The fix is not `theme!`, which asserts the `null` away. It is the `useTheme` wrapper above, which checks once and hands back a non-null value. That is what the `T | null` pattern for context gives you. The type makes "did you wrap this in a provider?" a question that the compiler asks for you.

```mistakes
- **Returning a bare array from a hook.** `return [a, b]` widens to `(A | B)[]`. Add `as const`, or return an object with named fields.
- **Defaulting a context to a fake object.** `createContext<Theme>({} as Theme)` hides a missing provider behind an empty object. Default to `null`, and check for it in a wrapper.
- **Asserting the context non-null at every call.** `useContext(Ctx)!` repeats the false promise everywhere. Narrow once in a `useX` hook that throws on `null`.
- **Calling a hook outside a component.** The examples here call hooks at module scope only to read their types. React requires hooks to run inside a component or another hook, and the type checker does not enforce that rule.
```

## Practice

```task
id: tr-custom-hook
title: Write a custom hook with a tuple return
goal: |
  Work in `~/lab/typing-react/ctx`. Write `useCounter.ts` that exports a hook `useCounter(start: number)`. It holds a `useState(start)` and returns `[count, increment] as const`, where `increment` is a `() => void` that adds one to the count.

  One check runs `tsc --declaration --emitDeclarationOnly --jsx react-jsx useCounter.ts` and looks for the return type `readonly [number, () => void]` in `useCounter.d.ts`.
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
  Work in `~/lab/typing-react/ctx`. Write `user.tsx` with `type User = { name: string }` and a `const UserContext = createContext<User | null>(null)`. Add a component `Name()` that reads `useContext(UserContext)` and returns `<span>{user.name}</span>` with no null check.

  The file is meant to fail the type check. One check runs `tsc --noEmit --jsx react-jsx user.tsx` and looks for `TS18047` in its output.
setup: |
  mkdir -p /home/learner/lab/typing-react/ctx
  cd /home/learner/lab/typing-react/ctx
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Type the context as `createContext<User | null>(null)`.'
  - 'Read `user.name` directly, with no `if (user)` guard.'
  - 'The check searches the `tsc ... 2>&1` output for `TS18047`.'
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
