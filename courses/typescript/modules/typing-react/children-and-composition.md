---
id: children-and-composition
title: Children and composition
summary: "Children are just another prop, named `children`, and its type is `ReactNode` — the type of anything React can render, from an element to a string to `null`. This lesson types `children` by hand, reaches for the `PropsWithChildren` helper that adds it for you, sees the compiler reject children passed to a component that never declared them, and types the two composition patterns — passing elements as props, and the render prop — that let components nest without knowing what they wrap."
minutes: 25
objectives:
  - "Type `children` with `ReactNode`, the type of any renderable value"
  - "Add `children` with the `PropsWithChildren<P>` helper"
  - "Explain why a component without a declared `children` prop rejects children"
  - "Pass an element as a prop and type it with `ReactNode`"
  - "Type a render prop — a function that returns renderable content"
sources:
  - title: "React docs: Passing JSX as children"
    url: https://react.dev/learn/passing-props-to-a-component#passing-jsx-as-children
  - title: "React docs: Using TypeScript"
    url: https://react.dev/learn/typescript
  - title: "DefinitelyTyped: @types/react"
    url: https://www.npmjs.com/package/@types/react
resources:
  - title: "React TypeScript Cheatsheet: Useful React types"
    url: https://react-typescript-cheatsheet.netlify.app/docs/basic/getting-started/basic_type_example
    kind: reference
    note: "The table of `ReactNode`, `ReactElement` and friends, with what each one accepts and when to reach for it."
  - title: "React docs: Extracting layout components"
    url: https://react.dev/learn/passing-props-to-a-component
    kind: docs
    note: "The runtime pattern of wrapping and composing components that this lesson gives types to."
---

## children is a prop named children

When you nest JSX inside a tag — `<Card>...</Card>` — React passes everything between the tags as a prop called `children`. There is nothing magic about it in the type system: it is an ordinary prop, and you type it like any other. Its type is **`ReactNode`**, the type of anything React knows how to render — an element, a string, a number, an array of them, `null`, `undefined`, `false`. Declare it, and the nesting type-checks:

```console runnable
$ mkdir -p ~/lab/typing-react/children

$ cd ~/lab/typing-react/children

$ npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 && echo installed
installed
```

```console runnable
$ cat > children.tsx <<'EOF'
import type { ReactNode, PropsWithChildren } from "react"

type CardProps = { title: string; children: ReactNode }

function Card({ title, children }: CardProps) {
  return <section><h2>{title}</h2>{children}</section>
}

type PanelProps = PropsWithChildren<{ heading: string }>

function Panel({ heading, children }: PanelProps) {
  return <div><strong>{heading}</strong>{children}</div>
}

const tree = (
  <Card title="Outer">
    <Panel heading="Inner">hello</Panel>
  </Card>
)
export { Card, Panel, tree }
EOF

$ tsc --declaration --emitDeclarationOnly --jsx react-jsx children.tsx

$ cat children.d.ts
import type { ReactNode, PropsWithChildren } from "react";
type CardProps = {
    title: string;
    children: ReactNode;
};
declare function Card({ title, children }: CardProps): import("react").JSX.Element;
type PanelProps = PropsWithChildren<{
    heading: string;
}>;
declare function Panel({ heading, children }: PanelProps): import("react").JSX.Element;
declare const tree: import("react").JSX.Element;
export { Card, Panel, tree };
```

`Card` types `children: ReactNode` by hand. `Panel` uses `PropsWithChildren<{ heading: string }>`, a helper from `@types/react` that takes your props and adds `children?: ReactNode` for you — the two are equivalent, and `PropsWithChildren` just saves the line. The `tree` nests a `Panel` inside a `Card`, with the string `"hello"` as the innermost child, and it all type-checks because a string is a `ReactNode`.

```quiz
id: tr-child-reactnode
question: "What is the type of the `children` prop?"
options:
  - text: "`ReactNode` — anything React can render: elements, strings, numbers, arrays, `null`"
    correct: true
  - "`JSX.Element`, exactly one element and nothing else"
  - "`string`, because children are rendered as text"
  - "`any`, because children are untyped"
explain: "`children` is typed `ReactNode`, the broad type of every renderable value — an element, a string or number, an array of nodes, or the empty values `null`/`undefined`/`false`. `JSX.Element` is narrower (one element); `ReactNode` is what you want for children."
```

## A component without children rejects them

Because `children` is a declared prop and nothing more, a component that does *not* declare it will not accept children — passing some is the same mistake as passing any other undeclared prop. In older `React.FC` code every component silently allowed children; typing props directly means you opt in, and the compiler holds you to it:

```console runnable
$ cat > nochildren.tsx <<'EOF'
type BadgeProps = { label: string }

function Badge({ label }: BadgeProps) {
  return <span>{label}</span>
}

const bad = <Badge label="new">extra content</Badge>
export { Badge, bad }
EOF

$ tsc --noEmit --jsx react-jsx nochildren.tsx
nochildren.tsx(7,14): error TS2322: Type '{ label: string; children: string; }' is not assignable to type 'IntrinsicAttributes & BadgeProps'.
  Property 'children' does not exist on type 'IntrinsicAttributes & BadgeProps'.
```

`Badge` declares only `label`, so the `"extra content"` between its tags is a `children` prop it never asked for — `TS2322`, with the second line naming the missing property precisely. If a component is meant to wrap content, say so: add `children: ReactNode` to its props, or wrap them in `PropsWithChildren`. The error is the type system keeping a leaf component a leaf.

## Composition: elements as props, and render props

Nesting through `children` is one way to compose; two others are worth typing. The first is **passing an element as a named prop** — a `Layout` that takes a `sidebar` and a `content`, each a `ReactNode`:

```console runnable
$ cat > slots.tsx <<'EOF'
import type { ReactNode } from "react"

type LayoutProps = { sidebar: ReactNode; content: ReactNode }

function Layout({ sidebar, content }: LayoutProps) {
  return <div><aside>{sidebar}</aside><main>{content}</main></div>
}

const page = <Layout sidebar={<nav>links</nav>} content={<article>body</article>} />
export { Layout, page }
EOF

$ tsc --noEmit --jsx react-jsx slots.tsx && echo clean
clean
```

Each slot is a `ReactNode`, so you can hand it an element, a string, or a whole subtree. The second pattern is the **render prop** — a prop that is a *function* returning renderable content, which lets the parent control what gets rendered while the child controls when and with what data:

```console runnable
$ cat > renderprop.tsx <<'EOF'
import type { ReactNode } from "react"

type MouseProps = { render: (x: number) => ReactNode }

function Tracker({ render }: MouseProps) {
  return <div>{render(42)}</div>
}

const used = <Tracker render={(x) => <span>at {x}</span>} />
export { Tracker, used }
EOF

$ tsc --noEmit --jsx react-jsx renderprop.tsx && echo clean
clean
```

`render` is typed `(x: number) => ReactNode` — give it the data, it hands back something to render. This is the same function-as-a-value idea from [[functions-as-types]], applied to UI: the type says exactly what the function receives and that it must return something renderable. Both patterns lean on `ReactNode` as the universal "renderable" type.

```mistakes
- **Typing `children` as `JSX.Element`.** That rejects a string child, an array of children, or `null`. Use `ReactNode`, which accepts them all.
- **Expecting a leaf component to accept children.** If it does not declare `children`, passing some is `TS2322`. Add `children: ReactNode` or `PropsWithChildren` when wrapping is intended.
- **Reaching for `PropsWithChildren` when you want required children.** It adds `children?` as *optional*. If a component must have children, declare `children: ReactNode` yourself.
- **Typing a render prop's return as `JSX.Element`.** A render prop may return a string or `null` too; `=> ReactNode` is the honest type.
```

## Practice

```task
id: tr-child-wrapper
title: Type a wrapper component
goal: |
  Work in `~/lab/typing-react/compose`. Write `box.tsx` with a component `Box` that takes a `tone: string` prop and `children`, typed with `PropsWithChildren<{ tone: string }>`, and returns `<div className={tone}>{children}</div>`. Use it as `<Box tone="warn">careful</Box>`.

  Confirm it type-checks.
setup: |
  mkdir -p /home/learner/lab/typing-react/compose
  cd /home/learner/lab/typing-react/compose
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Import `PropsWithChildren` from `react` as a type.'
  - 'Type the parameter `PropsWithChildren<{ tone: string }>`.'
  - 'Check with `tsc --noEmit --jsx react-jsx box.tsx`.'
checks:
  - name: The wrapper type-checks
    run: cd /home/learner/lab/typing-react/compose && tsc --noEmit --jsx react-jsx box.tsx && echo clean
    expect: clean
  - name: It uses PropsWithChildren
    run: cd /home/learner/lab/typing-react/compose && grep -q 'PropsWithChildren' box.tsx && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/typing-react/compose
  cd ~/lab/typing-react/compose
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > box.tsx <<'EOF'
  import type { PropsWithChildren } from "react"

  function Box({ tone, children }: PropsWithChildren<{ tone: string }>) {
    return <div className={tone}>{children}</div>
  }

  const b = <Box tone="warn">careful</Box>
  export { Box, b }
  EOF
  tsc --noEmit --jsx react-jsx box.tsx && echo clean
```

```task
id: tr-child-reject
title: Prove a leaf rejects children
goal: |
  Still in `~/lab/typing-react/compose`, write `leaf.tsx` with a component `Icon({ name }: { name: string })` returning `<i>{name}</i>`, then pass it children: `<Icon name="star">nope</Icon>`. Confirm the compiler rejects the children with `TS2322`.
setup: |
  mkdir -p /home/learner/lab/typing-react/compose
  cd /home/learner/lab/typing-react/compose
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Give `Icon` only a `name` prop — no `children`.'
  - 'Pass text between its tags.'
  - 'Redirect stderr: `tsc ... 2>&1`. The code is `TS2322`.'
checks:
  - name: Children on a leaf component are rejected
    run: cd /home/learner/lab/typing-react/compose && tsc --noEmit --jsx react-jsx leaf.tsx 2>&1 | grep -q 'TS2322' && echo caught
    expect: caught
solution: |
  mkdir -p ~/lab/typing-react/compose
  cd ~/lab/typing-react/compose
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > leaf.tsx <<'EOF'
  function Icon({ name }: { name: string }) {
    return <i>{name}</i>
  }

  const bad = <Icon name="star">nope</Icon>
  export { Icon, bad }
  EOF
  tsc --noEmit --jsx react-jsx leaf.tsx
```
