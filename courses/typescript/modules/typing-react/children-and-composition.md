---
id: children-and-composition
title: Children and composition
summary: "Children are another prop, named `children`, and its type is `ReactNode`, the type of anything that React can render, from an element to a string to `null`. This lesson types `children` by hand and then uses the `PropsWithChildren` helper that adds it for you. It watches the compiler reject children passed to a component that never declared them. Finally, it types two patterns that let components nest without knowing what they wrap, passing elements as props and the render prop."
minutes: 25
objectives:
  - "Type `children` with `ReactNode`, the type of any renderable value"
  - "Add `children` with the `PropsWithChildren<P>` helper"
  - "Explain why a component without a declared `children` prop rejects children"
  - "Pass an element as a prop and type it with `ReactNode`"
  - "Type a render prop, a function that returns renderable content"
sources:
  - title: "React docs: Passing JSX as Children"
    url: https://react.dev/learn/passing-props-to-a-component#passing-jsx-as-children
  - title: "React docs: Using TypeScript"
    url: https://react.dev/learn/typescript
  - title: "npm: @types/react"
    url: https://www.npmjs.com/package/@types/react
resources:
  - title: "React TypeScript Cheatsheet: Typing Component Props"
    url: https://react-typescript-cheatsheet.netlify.app/docs/basic/getting-started/basic_type_example
    kind: reference
    note: "Examples of `ReactNode`, `ReactElement` and the related types, with what each one accepts and when to use it."
  - title: "React docs: Passing Props to a Component"
    url: https://react.dev/learn/passing-props-to-a-component
    kind: docs
    note: "The runtime pattern of wrapping and composing components that this lesson gives types to."
---

## children is a prop named children

When you nest JSX inside a tag, as in `<Card>...</Card>`, React passes everything between the tags as a prop called `children`. The type system treats it as an ordinary prop, and you type it like any other. Its type is `ReactNode`, the type of anything that React knows how to render, such as an element, a string, a number, an array of them, `null`, `undefined` or `false`. Declare it, and the nesting type-checks:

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

The install prints `installed`, and `tsc` prints nothing and writes `children.d.ts`. `Card` types `children: ReactNode` by hand. `Panel` uses `PropsWithChildren<{ heading: string }>`, a helper from `@types/react` that takes your props and adds `children?: ReactNode` for you. The two differ in one way. `PropsWithChildren` makes `children` optional, while `Card` requires it. The `tree` nests a `Panel` inside a `Card`, with the string `"hello"` as the innermost child, and it all type-checks, because a string is a `ReactNode`.

```quiz
id: tr-child-reactnode
question: "What is the type of the `children` prop?"
options:
  - text: "`ReactNode`, because children can be anything that React renders"
    correct: true
  - "`JSX.Element`, because children are always one element"
  - "`string`, because children are rendered as text"
  - "`any`, because children are untyped"
explain: "`children` is typed `ReactNode`, the broad type of every renderable value. That covers an element, a string or number, an array of nodes and the empty values `null`, `undefined` and `false`. `JSX.Element` is narrower, a single element, so `ReactNode` is the type for children."
```

## A component without children rejects them

Because `children` is a declared prop and nothing more, a component that does not declare it does not accept children. Passing some is the same mistake as passing any other undeclared prop. In older `React.FC` code, every component allowed children without a word. When you type props directly, you opt in, and the compiler holds you to it:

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

`Badge` declares only `label`, so the `"extra content"` between its tags is a `children` prop that it never asked for. The error at `(7,14)`, the tag `Badge`, is `TS2322`, and its second line names the property that does not exist. If a component is meant to wrap content, say so. Add `children: ReactNode` to its props, or wrap them in `PropsWithChildren`. The error is the type system keeping a leaf component a leaf.

## Composition: elements as props, and render props

Nesting through `children` is one way to compose components, and two others are worth typing. The first is passing an element as a named prop, as in a `Layout` that takes a `sidebar` and a `content`, each a `ReactNode`:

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

Each slot is a `ReactNode`, so you can hand it an element, a string or a whole subtree. The second pattern is the *render prop*, a prop that is a function returning renderable content. It lets the parent control what gets rendered, while the child controls when and with what data:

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

`render` is typed `(x: number) => ReactNode`, so you give it the data, and it hands back something to render. This is the idea of a function as a value from [[functions-as-types]], applied to UI. The type says what the function receives and that it must return something renderable. Both patterns rely on `ReactNode` as the general type for anything renderable.

```mistakes
- **Typing `children` as `JSX.Element`.** That rejects a string child, an array of children or `null`. Use `ReactNode`, which accepts them all.
- **Expecting a leaf component to accept children.** If it does not declare `children`, passing some is `TS2322`. Add `children: ReactNode` or `PropsWithChildren` when the component is meant to wrap content.
- **Using `PropsWithChildren` when you want required children.** It adds `children?` as optional. If a component must have children, declare `children: ReactNode` yourself.
- **Typing the return of a render prop as `JSX.Element`.** A render prop may return a string or `null` too, so `=> ReactNode` is the accurate type.
```

## Practice

```task
id: tr-child-wrapper
title: Type a wrapper component
goal: |
  Work in `~/lab/typing-react/compose`. Write `box.tsx` with a component `Box` that takes a `tone: string` prop and `children`, typed with `PropsWithChildren<{ tone: string }>`, and returns `<div className={tone}>{children}</div>`. Use it as `<Box tone="warn">careful</Box>`.

  One check runs `tsc --noEmit --jsx react-jsx box.tsx`, which must report no errors. Another looks for `PropsWithChildren` in `box.tsx`.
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
  Work in `~/lab/typing-react/compose`. Write `leaf.tsx` with a component `Icon({ name }: { name: string })` that returns `<i>{name}</i>`, and then pass it children, as `<Icon name="star">nope</Icon>`.

  The file is meant to fail the type check. One check runs `tsc --noEmit --jsx react-jsx leaf.tsx` and looks for `TS2322` in its output.
setup: |
  mkdir -p /home/learner/lab/typing-react/compose
  cd /home/learner/lab/typing-react/compose
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Give `Icon` only a `name` prop, no `children`.'
  - 'Pass text between its tags.'
  - 'The check pipes `tsc ... 2>&1` into `grep` and looks for the code `TS2322`.'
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
