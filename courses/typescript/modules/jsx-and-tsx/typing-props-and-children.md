---
id: typing-props-and-children
title: "Typing props and children"
summary: "A component element is checked against the function behind it, and that function's first parameter — the props — is where the types live. This lesson types a component's props so the compiler catches a wrong attribute value (`TS2322`) and a missing required attribute (`TS2741`), then handles the special `children` prop: the content nested between a component's tags. A component only accepts children if its props type says so, typed as `ReactNode` to allow the full range of things JSX can nest — elements, strings, numbers, arrays, nothing — and a component that does not declare `children` rejects nested content outright."
minutes: 26
objectives:
  - "Type a component's props through its first function parameter"
  - "Read `TS2322` for a prop given the wrong type"
  - "Read `TS2741` for a missing required prop"
  - "Type the `children` prop with `ReactNode`"
  - "Explain why a component with no `children` in its props rejects nested content"
sources:
  - title: "TypeScript Handbook: JSX — Attribute type checking"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#attribute-type-checking
  - title: "TypeScript Handbook: JSX — Children"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#children-type-checking
  - title: "MDN: HTMLElement"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTMLElement
resources:
  - title: "React docs: Passing props to a component"
    url: https://react.dev/learn/passing-props-to-a-component
    kind: docs
    note: "The runtime meaning of the props object this lesson types: a single argument a component receives, with children delivered as a prop like any other."
  - title: "React TypeScript cheatsheet: function components"
    url: https://react-typescript-cheatsheet.netlify.app/docs/basic/getting-started/function_components/
    kind: reference
    note: "Community conventions for typing props and children, including why `ReactNode` is the usual type for `children` and when a narrower type is worth it."
---

## Props are the first parameter

A component is a function, and its first parameter is the props object. Type that parameter and you have typed the element's attributes: the compiler checks every attribute you pass in JSX against it. Get one wrong and the error lands on the attribute:

```console runnable
$ mkdir -p ~/lab/jsx-and-tsx/props

$ cd ~/lab/jsx-and-tsx/props

$ npm install --no-save @types/react @types/react-dom
added 7 packages in 2s

$ cat > badge.tsx <<'EOF'
function Badge(props: { label: string; count: number }) {
  return <span>{props.label}: {props.count}</span>
}
const wrongType = <Badge label="msgs" count="three" />
EOF

$ tsc --jsx react-jsx --noEmit badge.tsx
badge.tsx(4,37): error TS2322: Type 'string' is not assignable to type 'number'.
```

`count` is typed `number`, the JSX passed the string `"three"`, and the compiler rejects it with `TS2322` — the ordinary "not assignable" error, pointing at the attribute. The props object is where an element's contract is written; passing `count={3}` instead would type-check. An attribute is checked exactly as if you had called `Badge({ label: "msgs", count: "three" })` directly, because that is what the element compiles to.

Leave out a required prop entirely and the error changes to name the one that is missing:

```console runnable
$ cat > missing.tsx <<'EOF'
function Badge(props: { label: string; count: number }) {
  return <span>{props.label}: {props.count}</span>
}
const missing = <Badge label="msgs" />
EOF

$ tsc --jsx react-jsx --noEmit missing.tsx
missing.tsx(4,18): error TS2741: Property 'count' is missing in type '{ label: string; }' but required in type '{ label: string; count: number; }'.
```

`TS2741` spells out the gap: the props you supplied were `{ label: string }`, the props required were `{ label: string; count: number }`, and `count` is the difference. To make a prop optional, mark it with `?` in the props type (`count?: number`), and then omitting it is fine — the same optional-property rule as any object type.

```quiz
id: tpc-prop-errors
question: "A component's props are `{ title: string }`. You write `<Heading title={42} />`. Which error?"
options:
  - text: "`TS2322` — `number` is not assignable to the `string` the `title` prop requires"
    correct: true
  - "`TS2741` — a property is missing"
  - "`TS2339` — `title` does not exist"
  - "No error; JSX attributes are not type-checked"
explain: "A prop given the wrong type is `TS2322`, not assignable. `TS2741` is for a *missing* required prop; here the prop is present but has the wrong type."
```

## The children prop

The content nested between a component's opening and closing tags — `<Panel>this part</Panel>` — is delivered as a prop named `children`. A component only accepts children if its props type includes `children`, and the type you reach for is `ReactNode`: the union of everything JSX is allowed to nest, which is elements, strings, numbers, booleans, `null`, `undefined`, and arrays of those.

```console runnable
$ cat > panel.tsx <<'EOF'
import type { ReactNode } from "react"

function Panel(props: { title: string; children: ReactNode }) {
  return <section><h2>{props.title}</h2>{props.children}</section>
}

const view = (
  <Panel title="Inbox">
    <p>One message</p>
  </Panel>
)

export { view }
EOF

$ tsc --jsx react-jsx --noEmit panel.tsx

$ echo "exit $?"
exit 0
```

`Panel` declares `children: ReactNode`, so nesting a `<p>` inside `<Panel>` type-checks — the `<p>` becomes the `children` prop. `ReactNode` is deliberately wide because children can be almost anything: a single element here, but equally a string, a list mapped to elements, or nothing at all. For most container components it is exactly the right type.

## A component with no children rejects content

The flip side is strict. If a component's props do not mention `children`, nesting content inside it is an error — the compiler will not let you pass a prop the component never declared:

```console runnable
$ cat > pill.tsx <<'EOF'
function Pill(props: { text: string }) {
  return <span>{props.text}</span>
}
const tooMany = <Pill text="new">extra</Pill>
EOF

$ tsc --jsx react-jsx --noEmit pill.tsx
pill.tsx(4,18): error TS2322: Type '{ text: string; children: string; }' is not assignable to type 'IntrinsicAttributes & { text: string; }'.
  Property 'children' does not exist on type 'IntrinsicAttributes & { text: string; }'.
```

The message is precise: you handed the element `{ text: string; children: string }`, but `Pill`'s props are only `{ text: string }`, so `children` "does not exist" on them. A component is closed by default — it takes exactly the props it declares and no more. If you want it to wrap content, you add `children` to its props type on purpose. This explicitness is the point: a component's signature tells you at a glance whether it is a container or a leaf.

```quiz
id: tpc-children
question: "You write `<Divider>text</Divider>`, but `Divider`'s props are `{ color: string }` with no `children`. What happens?"
options:
  - text: "An error — `children` is not a declared prop of `Divider`, so nesting content is rejected"
    correct: true
  - "It works; `children` is always allowed"
  - "The text is silently ignored"
  - "`Divider` must be lowercase to take children"
explain: "A component accepts children only if its props type includes `children`. `Divider` declares only `color`, so passing nested content adds a `children` prop it never declared, and the compiler rejects it."
```

```mistakes
- **Confusing `TS2322` and `TS2741`.** A prop with the *wrong type* is `TS2322` (not assignable); a *missing required* prop is `TS2741`. The error names which problem you have.
- **Expecting every component to take children.** It takes children only if its props type says `children`. Add `children: ReactNode` when you mean it to wrap content.
- **Typing `children` too narrowly by accident.** `children: string` forbids nesting an element. Use `ReactNode` unless you deliberately want to restrict what can be nested.
- **Forgetting that an attribute is a function argument.** `<C x={v} />` is `C({ x: v })`; the same assignability rules you know from objects apply unchanged.
```

## Practice

```task
id: tpc-typed-props
title: Catch a wrong prop type
goal: |
  Work in `~/lab/jsx-and-tsx/props`. Write `avatar.tsx` with a component `Avatar` whose props are `{ src: string; size: number }`, returning an `<img>` using them. Render it once **correctly** with a numeric `size` (`<Avatar src="/me.png" size={48} />`). The file must type-check.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/props
  cd /home/learner/lab/jsx-and-tsx/props && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'Props are the first parameter: `function Avatar(props: { src: string; size: number })`.'
  - 'Pass `size` as a number in braces: `size={48}`, not `size="48"`.'
  - 'Type-check with `tsc --jsx react-jsx --noEmit avatar.tsx`.'
checks:
  - name: The component type-checks with a numeric size
    run: cd /home/learner/lab/jsx-and-tsx/props && tsc --jsx react-jsx --noEmit avatar.tsx && grep -qE 'size=\{48\}' avatar.tsx && echo ok
    expect: ok
solution: |
  cd ~/lab/jsx-and-tsx/props
  cat > avatar.tsx <<'EOF'
  function Avatar(props: { src: string; size: number }) {
    return <img src={props.src} width={props.size} height={props.size} />
  }
  const view = <Avatar src="/me.png" size={48} />
  export { view }
  EOF
  tsc --jsx react-jsx --noEmit avatar.tsx
```

```task
id: tpc-container
title: A container that takes children
goal: |
  Still in `~/lab/jsx-and-tsx/props`, write `card.tsx` with a component `Card` whose props are `{ title: string; children: ReactNode }` (import `ReactNode` from `react`). Render a `<Card title="Hi">` with a nested `<p>` inside. It must type-check — proving the `children` prop is declared and accepts an element.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/props
  cd /home/learner/lab/jsx-and-tsx/props && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'Import the type: `import type { ReactNode } from "react"`.'
  - 'Declare `children: ReactNode` in the props type.'
  - 'Nest a `<p>` between `<Card ...>` and `</Card>`.'
checks:
  - name: The container type-checks with nested children
    run: 'cd /home/learner/lab/jsx-and-tsx/props && tsc --jsx react-jsx --noEmit card.tsx && grep -q ''children: ReactNode'' card.tsx && echo ok'
    expect: ok
solution: |
  cd ~/lab/jsx-and-tsx/props
  cat > card.tsx <<'EOF'
  import type { ReactNode } from "react"
  function Card(props: { title: string; children: ReactNode }) {
    return <section><h3>{props.title}</h3>{props.children}</section>
  }
  const view = (
    <Card title="Hi">
      <p>Body text</p>
    </Card>
  )
  export { view }
  EOF
  tsc --jsx react-jsx --noEmit card.tsx
```
