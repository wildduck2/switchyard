---
id: function-components-and-props
title: Function components and props
summary: "A React component is, to the type system, an ordinary function that takes one argument — the props object — and returns an element. This lesson types that props argument with a plain object type, lets the compiler infer the component's return as `JSX.Element`, watches it reject a wrong or missing prop at the call site, and explains why most TypeScript React code types props directly on the parameter and skips the `React.FC` wrapper that older guides reach for."
minutes: 26
objectives:
  - "Type a function component's props with a plain object type on the parameter"
  - "Read the inferred return type `JSX.Element`"
  - "Watch the compiler reject a wrong prop type and a missing required prop at the JSX call site"
  - "Give a prop a default and make it optional with `?`"
  - "Explain why `React.FC` is usually skipped in favour of typing the parameter directly"
sources:
  - title: "React docs: Using TypeScript"
    url: https://react.dev/learn/typescript
  - title: "TypeScript Handbook: JSX"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html
  - title: "DefinitelyTyped: @types/react"
    url: https://www.npmjs.com/package/@types/react
resources:
  - title: "React TypeScript Cheatsheet: Function components"
    url: https://react-typescript-cheatsheet.netlify.app/docs/basic/getting-started/function_components
    kind: reference
    note: "The community reference that popularised typing props on the parameter and skipping the FC wrapper, with the reasoning spelled out."
  - title: "React docs: Passing props to a component"
    url: https://react.dev/learn/passing-props-to-a-component
    kind: docs
    note: "The runtime side — what props are and how they flow from parent to child. This lesson puts a type on that object."
---

## A component is a function from props to an element

React has a runtime, a renderer and a mental model all its own, but the type system sees something very plain: a **function component is a function that takes one argument — the props object — and returns an element**. Type the props, and the whole component is typed.

The props argument is an ordinary object type. You can write it inline, but a named type reads better and can be reused:

Everything in this module needs React's type declarations, which are not part of the base toolchain — you install them into your project once, the same `@types` package you met in [[typing-an-untyped-library]]. Start a folder and pull them in:

```console runnable
$ mkdir -p ~/lab/typing-react/components

$ cd ~/lab/typing-react/components

$ npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 && echo installed
installed
```

`@types/react` is the declaration package for React: it has no runtime code, only the types for `useState`, `JSX`, event objects and everything else this module uses. With it in `node_modules`, the compiler can resolve `import ... from "react"` and check your components. Now write one:

```console runnable
$ cat > greeting.tsx <<'EOF'
type GreetingProps = { name: string; count?: number }

function Greeting({ name, count = 0 }: GreetingProps) {
  return <p>Hello {name}, seen {count} times</p>
}

const ok = <Greeting name="Ada" count={3} />
export { Greeting, ok }
EOF

$ tsc --declaration --emitDeclarationOnly --jsx react-jsx greeting.tsx

$ cat greeting.d.ts
type GreetingProps = {
    name: string;
    count?: number;
};
declare function Greeting({ name, count }: GreetingProps): import("react").JSX.Element;
declare const ok: import("react").JSX.Element;
export { Greeting, ok };
```

Two things to read off the declaration. First, the file is `.tsx`, not `.ts` — the `x` is what turns on JSX parsing, and you met it in [[jsx-and-tsx]]. Second, you annotated only the parameter — `{ name, count = 0 }: GreetingProps` — and the compiler worked out the rest: `Greeting` is a function returning `import("react").JSX.Element`, the type every JSX expression has. You did not write the return type, and you almost never do; the component's type is its props type.

The `--jsx react-jsx` flag picks the automatic JSX runtime, the modern default from React 17 on. In a real project it lives in `tsconfig.json` and you never pass it by hand; here, with single files on the command line, it is spelled out so each example stands alone.

```quiz
id: tr-fc-return
question: "In `function Greeting(props: GreetingProps)` that returns some JSX, what return type does the compiler infer?"
options:
  - text: "`JSX.Element` — the type every JSX expression has; you rarely write it yourself"
    correct: true
  - "`string`, because JSX compiles to strings"
  - "`void`, because components have side effects"
  - "`GreetingProps`, the same as the parameter"
explain: "A JSX expression has type `JSX.Element` (spelled `import(\"react\").JSX.Element` in an emitted declaration). A component returns one, so its return type is inferred as `JSX.Element`. You annotate the props; the return follows."
```

## The compiler checks the call site

Typing the props is not decoration — it makes every use of the component a checked call. React spells that call as a JSX tag, and the attributes are the props. Pass the wrong type, or leave a required one out, and the compiler stops you exactly where the mistake is:

```console runnable
$ cat > badprops.tsx <<'EOF'
type GreetingProps = { name: string; count?: number }

function Greeting({ name, count = 0 }: GreetingProps) {
  return <p>Hello {name}, seen {count} times</p>
}

const bad = <Greeting name={42} />
const missing = <Greeting count={3} />
export { bad, missing }
EOF

$ tsc --noEmit --jsx react-jsx badprops.tsx
badprops.tsx(7,23): error TS2322: Type 'number' is not assignable to type 'string'.
badprops.tsx(8,18): error TS2741: Property 'name' is missing in type '{ count: number; }' but required in type 'GreetingProps'.
```

`name={42}` is `TS2322` — a `number` where the prop type says `string`. The missing `name` is `TS2741`, naming the exact property that is absent and the type that required it. This is the whole payoff of typing props: a typo or a forgotten attribute is a compile error at the call, not a blank screen at runtime. Notice `count` was fine to omit in both cases — it is `count?`, optional, and the component supplies `= 0` as a default when it is left off.

```mistakes
- **Using `.ts` for a file with JSX.** JSX only parses in a `.tsx` file. A `.ts` file reports a cascade of syntax errors on the first `<`.
- **Annotating the return type by hand.** `function C(props: P): JSX.Element` is redundant — the compiler infers it. Type the props and let the return follow.
- **Forgetting to install `@types/react`.** Without it, `import ... from "react"` is an unresolved module and every hook and type is missing. It is a dev dependency of any TypeScript React project.
- **Marking a prop optional but reading it as if required.** `count?: number` can be `undefined`; give it a default (`count = 0`) or handle the `undefined`, or the arithmetic downstream is a type error.
```

## Why `React.FC` is usually skipped

Older tutorials type a component by annotating the *variable* with `React.FC` (short for "function component") instead of the parameter:

```console runnable
$ cat > fc.tsx <<'EOF'
import type { FC } from "react"

type CardProps = { title: string }

const Card: FC<CardProps> = ({ title }) => <h2>{title}</h2>

export { Card }
EOF

$ tsc --declaration --emitDeclarationOnly --jsx react-jsx fc.tsx

$ cat fc.d.ts
import type { FC } from "react";
type CardProps = {
    title: string;
};
declare const Card: FC<CardProps>;
export { Card };
```

This type-checks and is not wrong — `FC<CardProps>` says "a function component whose props are `CardProps`." But the community has largely moved away from it, for concrete reasons. `FC` historically added an implicit `children` prop to every component, so a component that accepted no children still silently allowed them; that was removed in `@types/react` 18, but the habit of distrust stuck. `FC` also makes a *generic* component awkward to write (the subject of a later lesson in this module), and it does not play well with `defaultProps`. Typing the parameter directly — `function Card({ title }: CardProps)` — has none of these quirks, reads as plain TypeScript, and is what the React docs themselves now show. Reach for `FC` only if a codebase already uses it everywhere; in new code, type the parameter.

```quiz
id: tr-fc-skip
question: "Why do modern TypeScript React codebases usually type the props parameter directly instead of using `React.FC`?"
options:
  - text: "`FC` once forced an implicit `children` prop, complicates generic components, and typing the parameter is plainer"
    correct: true
  - "`React.FC` does not exist in `@types/react`"
  - "`FC` makes the component run slower at runtime"
  - "Typing the parameter is the only way to get prop checking"
explain: "`FC` added implicit `children` (removed in @types/react 18 but it left a bad taste), makes generic components awkward, and does not fit `defaultProps` well. Typing the parameter directly avoids all of that and reads as ordinary TypeScript. Both forms check props; the direct form is simply preferred."
```

## Practice

```task
id: tr-fc-build-component
title: Type a function component
goal: |
  Work in `~/lab/typing-react/practice`. Write `button.tsx` with a props type `ButtonProps` holding `label: string` and an optional `disabled?: boolean`, and a function component `Button({ label, disabled = false }: ButtonProps)` that returns `<button disabled={disabled}>{label}</button>`. Use it once as `<Button label="Save" />`.

  Confirm it type-checks under the automatic JSX runtime.
setup: |
  mkdir -p /home/learner/lab/typing-react/practice
  cd /home/learner/lab/typing-react/practice
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'The file must be `.tsx` for JSX to parse.'
  - 'Type the parameter: `function Button({ label, disabled = false }: ButtonProps)`.'
  - 'Check with `tsc --noEmit --jsx react-jsx button.tsx`.'
checks:
  - name: The component type-checks
    run: cd /home/learner/lab/typing-react/practice && tsc --noEmit --jsx react-jsx button.tsx && echo clean
    expect: clean
  - name: Props are typed on the parameter, not with FC
    run: cd /home/learner/lab/typing-react/practice && grep -q 'ButtonProps' button.tsx && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/typing-react/practice
  cd ~/lab/typing-react/practice
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > button.tsx <<'EOF'
  type ButtonProps = { label: string; disabled?: boolean }

  function Button({ label, disabled = false }: ButtonProps) {
    return <button disabled={disabled}>{label}</button>
  }

  const save = <Button label="Save" />
  export { Button, save }
  EOF
  tsc --noEmit --jsx react-jsx button.tsx && echo clean
```

```task
id: tr-fc-catch-bad-prop
title: Catch a wrong prop at the call site
goal: |
  Still in `~/lab/typing-react/practice`, write `misuse.tsx` with a component `Tag({ text }: { text: string })` returning `<span>{text}</span>`, then use it with a number: `<Tag text={99} />`. Confirm the compiler rejects it with `TS2322`.
setup: |
  mkdir -p /home/learner/lab/typing-react/practice
  cd /home/learner/lab/typing-react/practice
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Give the prop type `text: string` and pass `text={99}`.'
  - 'Redirect stderr so the grep sees it: `tsc ... 2>&1`.'
  - 'The error code is `TS2322`.'
checks:
  - name: The wrong prop type is rejected
    run: cd /home/learner/lab/typing-react/practice && tsc --noEmit --jsx react-jsx misuse.tsx 2>&1 | grep -q 'TS2322' && echo caught
    expect: caught
solution: |
  mkdir -p ~/lab/typing-react/practice
  cd ~/lab/typing-react/practice
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > misuse.tsx <<'EOF'
  function Tag({ text }: { text: string }) {
    return <span>{text}</span>
  }

  const bad = <Tag text={99} />
  export { Tag, bad }
  EOF
  tsc --noEmit --jsx react-jsx misuse.tsx
```
