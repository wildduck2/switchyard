---
id: function-components-and-props
title: Function components and props
summary: "To the type system, a React component is an ordinary function that takes one argument, the props object, and returns an element. This lesson types that props argument with a plain object type and lets the compiler infer the return type of the component as `JSX.Element`. It then watches the compiler reject a wrong or missing prop at the call site. Finally, it explains why most TypeScript React code types the props on the parameter and skips the `React.FC` wrapper that older guides use."
minutes: 26
objectives:
  - "Type the props of a function component with a plain object type on the parameter"
  - "Read the inferred return type `JSX.Element`"
  - "Watch the compiler reject a wrong prop type and a missing required prop at the JSX call site"
  - "Give a prop a default and make it optional with `?`"
  - "Explain why `React.FC` is usually skipped in favor of typing the parameter directly"
sources:
  - title: "React docs: Using TypeScript"
    url: https://react.dev/learn/typescript
  - title: "TypeScript Handbook: JSX"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html
  - title: "npm: @types/react"
    url: https://www.npmjs.com/package/@types/react
resources:
  - title: "React TypeScript Cheatsheet: Function Components"
    url: https://react-typescript-cheatsheet.netlify.app/docs/basic/getting-started/function_components
    kind: reference
    note: "The community reference that made typing props on the parameter and skipping the `FC` wrapper popular, with the reasoning spelled out."
  - title: "React docs: Passing Props to a Component"
    url: https://react.dev/learn/passing-props-to-a-component
    kind: docs
    note: "The runtime side, covering what props are and how they flow from parent to child. This lesson puts a type on that object."
---

## A component is a function from props to an element

React has a runtime, a renderer and a way of thinking all its own, but the type system sees something plain. A *function component* is a function that takes one argument, the props object, and returns an element. Type the props, and the whole component is typed.

Everything in this module needs the type declarations for React, which are not part of the base toolchain. You install them into your project once, the same kind of `@types` package that [[typing-an-untyped-library]] covers. Start a folder and install them:

```console runnable
$ mkdir -p ~/lab/typing-react/components

$ cd ~/lab/typing-react/components

$ npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 && echo installed
installed
```

The command hides the npm output and prints `installed` when the install succeeds. `@types/react` is the declaration package for React. It has no runtime code, only the types for `useState`, `JSX`, event objects and everything else that this module uses. With it in `node_modules`, the compiler can resolve `import ... from "react"` and check your components.

The props argument is an ordinary object type. You can write it inline, but a named type reads better and can be reused. Now write a component:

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

`tsc` prints nothing and writes `greeting.d.ts`, which shows two things. First, the file is `.tsx`, not `.ts`, because the `x` is what turns on JSX parsing, as [[jsx-and-tsx]] covers. Second, you annotated only the parameter, `{ name, count = 0 }: GreetingProps`, and the compiler worked out the rest. `Greeting` is a function that returns `import("react").JSX.Element`, the type that every JSX expression has. The declaration keeps `{ name, count }` without the `= 0`, because a default value is part of the body, not of the type. You did not write the return type, and you almost never do. What you type on a component is its props.

The `--jsx react-jsx` flag picks the automatic JSX runtime, the default since React 17. In a real project, the setting lives in `tsconfig.json` and you never pass it by hand. Here, with single files on the command line, each example spells it out so that it stands alone.

```quiz
id: tr-fc-return
question: "In `function Greeting(props: GreetingProps)` that returns some JSX, what return type does the compiler infer?"
options:
  - text: "`JSX.Element`, because that is the type of every JSX expression"
    correct: true
  - "`string`, because JSX compiles to strings"
  - "`void`, because components have side effects"
  - "`GreetingProps`, because the return matches the parameter"
explain: "A JSX expression has type `JSX.Element`, spelled `import(\"react\").JSX.Element` in an emitted declaration. A component returns one, so its return type is inferred as `JSX.Element`. You annotate the props, and the return type follows."
```

## The compiler checks the call site

Typing the props makes every use of the component a checked call. React writes that call as a JSX tag, and the attributes are the props. Pass the wrong type, or leave a required prop out, and the compiler stops you where the mistake is:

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

`name={42}` at `(7,23)`, the attribute `name`, is `TS2322`, a `number` where the prop type says `string`. The missing `name` at `(8,18)`, the tag `Greeting`, is `TS2741`, which names the absent property and the type that required it. That is what typing props gives you. A typo or a forgotten attribute is a compile error at the call, not a blank screen at runtime. `count` was fine to leave out in both cases, because it is `count?`, optional, and the component supplies `= 0` as a default when it is left off.

```mistakes
- **Using `.ts` for a file with JSX.** JSX parses only in a `.tsx` file. A `.ts` file reports a confusing syntax error at the first `<`.
- **Annotating the return type by hand.** `function C(props: P): JSX.Element` repeats what the compiler infers. Type the props, and let the return type follow.
- **Forgetting to install `@types/react`.** Without it, `import ... from "react"` is an unresolved module, and every hook and type is missing. It is a dev dependency of any TypeScript React project.
- **Marking a prop optional but reading it as if it were required.** `count?: number` can be `undefined`. Give it a default, such as `count = 0`, or handle the `undefined`, or the arithmetic later is a type error.
```

## Why `React.FC` is usually skipped

Older tutorials type a component by annotating the variable with `React.FC`, short for "function component", instead of the parameter:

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

This type-checks and is not wrong. `FC<CardProps>` says "a function component whose props are `CardProps`." The community has largely moved away from it, though, for concrete reasons. `FC` used to add an implicit `children` prop to every component, so a component that took no children still allowed them without a word. `@types/react` 18 removed that, but the distrust stuck. `FC` also makes a generic component awkward to write, and a later lesson in this module covers generic components. Typing the parameter directly, as in `function Card({ title }: CardProps)`, has neither problem, reads as plain TypeScript and is what the React docs show. Use `FC` only if a codebase already uses it everywhere, and type the parameter in new code.

```quiz
id: tr-fc-skip
question: "Why do modern TypeScript React codebases usually type the props parameter directly instead of using `React.FC`?"
options:
  - text: "Habit and simplicity, because `FC` once added an implicit `children` prop and makes generic components awkward"
    correct: true
  - "`React.FC` is missing, because `@types/react` removed it"
  - "Speed, because `FC` makes the component run slower"
  - "Checking, because only a typed parameter checks the props"
explain: "`FC` used to add an implicit `children` prop, which `@types/react` 18 removed, and it makes generic components awkward. Typing the parameter directly avoids both and reads as ordinary TypeScript. Both forms check props, and the direct form is the one that most code prefers."
```

## Practice

```task
id: tr-fc-build-component
title: Type a function component
goal: |
  Work in `~/lab/typing-react/practice`. Write `button.tsx` with a props type `ButtonProps` that holds `label: string` and an optional `disabled?: boolean`. Add a function component `Button({ label, disabled = false }: ButtonProps)` that returns `<button disabled={disabled}>{label}</button>`, and use it once as `<Button label="Save" />`.

  One check runs `tsc --noEmit --jsx react-jsx button.tsx`, which must report no errors. Another looks for `ButtonProps` in `button.tsx`.
setup: |
  mkdir -p /home/learner/lab/typing-react/practice
  cd /home/learner/lab/typing-react/practice
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'The file must be `.tsx` for JSX to parse.'
  - 'Type the parameter, as in `function Button({ label, disabled = false }: ButtonProps)`.'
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
  Work in `~/lab/typing-react/practice`. Write `misuse.tsx` with a component `Tag({ text }: { text: string })` that returns `<span>{text}</span>`, and then use it with a number, as `<Tag text={99} />`.

  The file is meant to fail the type check. One check runs `tsc --noEmit --jsx react-jsx misuse.tsx` and looks for `TS2322` in its output.
setup: |
  mkdir -p /home/learner/lab/typing-react/practice
  cd /home/learner/lab/typing-react/practice
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Give the prop type `text: string` and pass `text={99}`.'
  - 'The check pipes `tsc ... 2>&1` into `grep`, so it sees every line of the output.'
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
