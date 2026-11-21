---
id: typing-props-and-children
title: "Typing props and children"
summary: "A component element is checked against the function behind it, and the first parameter of that function, the props, is where the types live. This lesson types the props of a component, so the compiler catches a wrong attribute value with `TS2322` and a missing required attribute with `TS2741`. It then handles the special `children` prop, the content nested between the tags of a component. A component accepts children only if its props type says so. The usual type is `ReactNode`, which allows everything that JSX can nest, such as elements, strings, numbers, arrays and nothing at all. A component that does not declare `children` rejects nested content."
minutes: 26
objectives:
  - "Type the props of a component through its first function parameter"
  - "Read `TS2322` for a prop given the wrong type"
  - "Read `TS2741` for a missing required prop"
  - "Type the `children` prop with `ReactNode`"
  - "Explain why a component with no `children` in its props rejects nested content"
sources:
  - title: "TypeScript Handbook: JSX, Attribute Type Checking"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#attribute-type-checking
  - title: "TypeScript Handbook: JSX, Children Type Checking"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#children-type-checking
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
resources:
  - title: "React docs: Passing Props to a Component"
    url: https://react.dev/learn/passing-props-to-a-component
    kind: docs
    note: "The runtime meaning of the props object that this lesson types. A component receives a single argument, and children arrive as a prop like any other."
  - title: "React TypeScript Cheatsheet: Function Components"
    url: https://react-typescript-cheatsheet.netlify.app/docs/basic/getting-started/function_components/
    kind: reference
    note: "Community conventions for typing props and children, including why `ReactNode` is the usual type for `children` and when a narrower type is worth it."
---

## Props are the first parameter

A component is a function, and its first parameter is the props object. Type that parameter, and you have typed the attributes of the element, because the compiler checks every attribute that you pass in JSX against it. Get one wrong, and the error lands on the attribute:

```console runnable
$ mkdir -p ~/lab/jsx-and-tsx/props

$ cd ~/lab/jsx-and-tsx/props

$ npm install --no-save @types/react @types/react-dom
up to date, audited 4 packages in 678ms

found 0 vulnerabilities

$ cat > badge.tsx <<'EOF'
function Badge(props: { label: string; count: number }) {
  return <span>{props.label}: {props.count}</span>
}
const wrongType = <Badge label="msgs" count="three" />
EOF

$ tsc --jsx react-jsx --noEmit badge.tsx
badge.tsx(4,39): error TS2322: Type 'string' is not assignable to type 'number'.
```

`count` is typed `number`, the JSX passed the string `"three"`, and the compiler rejects it with `TS2322`, the ordinary error for a value that is not assignable. It points at `(4,39)`, the attribute `count`. The props object is where the contract of an element is written, and passing `count={3}` instead would type-check. An attribute is checked as if you had called `Badge({ label: "msgs", count: "three" })`, because the element hands that props object to `Badge`.

Leave out a required prop, and the error changes to name the one that is missing:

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

The error points at `(4,18)`, the name `Badge` in the tag. `TS2741` spells out the gap. The props that you supplied were `{ label: string }`, the props required were `{ label: string; count: number }`, and `count` is the difference. To make a prop optional, mark it with `?` in the props type, as in `count?: number`, and then you can leave it out. That is the same rule for optional properties as in any object type.

```quiz
id: tpc-prop-errors
question: "A component's props are `{ title: string }`. You write `<Heading title={42} />`. Which error?"
options:
  - text: "`TS2322`, because `number` is not assignable to the `string` that the `title` prop requires"
    correct: true
  - "`TS2741`, because a property is missing"
  - "`TS2339`, because `title` does not exist"
  - "No error, because JSX attributes are not type-checked"
explain: "A prop with the wrong type is `TS2322`, not assignable. `TS2741` is for a missing required prop, and here the prop is present but has the wrong type."
```

## The children prop

The content nested between the opening and closing tags of a component, such as `this part` in `<Panel>this part</Panel>`, arrives as a prop named `children`. A component accepts children only if its props type includes `children`. The usual type is `ReactNode`, the union of everything that JSX is allowed to nest, such as elements, strings, numbers, booleans, `null`, `undefined` and arrays of those.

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

`Panel` declares `children: ReactNode`, so nesting a `<p>` inside `<Panel>` type-checks. The `<p>` becomes the `children` prop. `ReactNode` is wide on purpose, because children can be almost anything. Here it is a single element, but it could be a string, a list mapped to elements or nothing at all. For most container components, it is the right type.

## A component with no children rejects content

The other side of the rule is strict. If the props of a component do not mention `children`, nesting content inside it is an error. The compiler will not let you pass a prop that the component never declared:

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

The error points at `(4,18)`, the name `Pill` in the tag, and the message is precise. You gave the element `{ text: string; children: string }`, but the props of `Pill` are only `{ text: string }`, so `children` "does not exist" on them. `IntrinsicAttributes` holds the attributes that every component accepts, such as `key` in React, and it does not include `children`. A component is closed by default. It takes the props that it declares and no more. If you want it to wrap content, you add `children` to its props type on purpose. That makes the signature of a component tell you at a glance whether it is a container or a leaf.

```quiz
id: tpc-children
question: "You write `<Divider>text</Divider>`, but `Divider`'s props are `{ color: string }` with no `children`. What happens?"
options:
  - text: "An error, because `children` is not a declared prop of `Divider`"
    correct: true
  - "It works, because `children` is always allowed"
  - "The text is dropped, because the compiler removes undeclared props"
  - "An error, because `Divider` must be lowercase to take children"
explain: "A component accepts children only if its props type includes `children`. `Divider` declares only `color`, so nested content adds a `children` prop that it never declared, and the compiler rejects it."
```

```mistakes
- **Confusing `TS2322` and `TS2741`.** A prop with the wrong type is `TS2322`, not assignable, and a missing required prop is `TS2741`. The error names which problem you have.
- **Expecting every component to take children.** It takes children only if its props type says `children`. Add `children: ReactNode` when you mean it to wrap content.
- **Typing `children` too narrowly by accident.** `children: string` forbids nesting an element. Use `ReactNode` unless you want to restrict what can be nested.
- **Forgetting that the attributes are one function argument.** `<C x={v} />` hands `C` the object `{ x: v }`, so the assignability rules that you know from objects apply unchanged.
```

## Practice

```task
id: tpc-typed-props
title: Render a component with typed props
goal: |
  Work in `~/lab/jsx-and-tsx/props`. Write `avatar.tsx` with a component `Avatar` whose props are `{ src: string; size: number }` and that returns an `<img>` that uses them. Render it once with a numeric `size`, as `<Avatar src="/me.png" size={48} />`.

  One check runs `tsc --jsx react-jsx --noEmit avatar.tsx`, which must report no errors, and looks for `size={48}` in `avatar.tsx`.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/props
  cd /home/learner/lab/jsx-and-tsx/props && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'Props are the first parameter, as in `function Avatar(props: { src: string; size: number })`.'
  - 'Pass `size` as a number in braces, `size={48}`, not `size="48"`.'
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
  Work in `~/lab/jsx-and-tsx/props`. Write `card.tsx` with a component `Card` whose props are `{ title: string; children: ReactNode }`, with `ReactNode` imported from `react`. Render a `<Card title="Hi">` with a nested `<p>` inside. It type-checks only if the `children` prop is declared and accepts an element.

  One check runs `tsc --jsx react-jsx --noEmit card.tsx`, which must report no errors, and looks for `children: ReactNode` in `card.tsx`.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/props
  cd /home/learner/lab/jsx-and-tsx/props && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'Import the type with `import type { ReactNode } from "react"`.'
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
