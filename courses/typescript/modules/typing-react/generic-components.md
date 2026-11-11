---
id: generic-components
title: Generic components
summary: "A generic component is a component with a type parameter: a `List<T>` that renders items of any type and infers that type from the `items` you pass, so the render callback receives a correctly typed element with no annotation. This lesson writes one, watches inference tie the data and the callback together so a wrong field is caught, and meets the one syntax wrinkle `.tsx` forces — a bare `<T>` on an arrow function reads as a JSX tag, so a generic arrow needs the `<T,>` trailing comma."
minutes: 25
objectives:
  - "Write a component generic over its data with a type parameter"
  - "Let the component infer its type parameter from a prop"
  - "Watch inference tie a prop and a callback together and reject a wrong field"
  - "Explain why a generic arrow function needs `<T,>` in a `.tsx` file"
  - "Choose between a generic `function` component and a `<T,>` arrow"
sources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
  - title: "React docs: Using TypeScript"
    url: https://react.dev/learn/typescript
  - title: "TypeScript Handbook: JSX"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html
resources:
  - title: "React TypeScript Cheatsheet: Generic components"
    url: https://react-typescript-cheatsheet.netlify.app/docs/advanced/patterns_by_usecase/#generic-components
    kind: reference
    note: "The generic-component pattern with the `<T,>` arrow caveat and when a generic list earns its keep."
  - title: "TypeScript Handbook: Type parameter defaults"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-parameter-defaults
    kind: docs
    note: "The generics chapter this builds on — a component's type parameter follows the same rules as a function's, covered in the generics module."
---

## A component generic over its data

Some components do not care what type their data is — a list, a table, a dropdown — they just render whatever you give them. Make the data type a **type parameter** and the component works over any type while keeping it checked. This is the generics of [[generics]], put on a component:

```console runnable
$ mkdir -p ~/lab/typing-react/generic

$ cd ~/lab/typing-react/generic

$ npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 && echo installed
installed
```

```console runnable
$ cat > list.tsx <<'EOF'
import type { ReactNode } from "react"

type ListProps<T> = {
  items: T[]
  render: (item: T) => ReactNode
}

function List<T>({ items, render }: ListProps<T>) {
  return <ul>{items.map((item, i) => <li key={i}>{render(item)}</li>)}</ul>
}

type User = { id: number; name: string }
const users: User[] = [{ id: 1, name: "Ada" }, { id: 2, name: "Linus" }]

const rendered = <List items={users} render={(u) => u.name} />
export { List, rendered }
EOF

$ tsc --noEmit --jsx react-jsx list.tsx && echo clean
clean
```

`List<T>` declares a type parameter `T`; its props are `ListProps<T>` — an array of `T` and a `render` callback from a `T` to something renderable. At the use site `<List items={users} render={(u) => u.name} />`, you wrote no type argument, yet it all checks: the compiler **inferred** `T` as `User` from `items={users}`, and that flowed into `render`, so `u` is a `User` and `u.name` is valid. One component, any element type, fully typed.

```quiz
id: tr-generic-infer
question: "In `<List items={users} render={(u) => u.name} />` where `List<T>` is generic, how does `u` get the type `User`?"
options:
  - text: "`T` is inferred as `User` from `items={users}`, and that flows into `render`, typing `u` as `User`"
    correct: true
  - "`u` is always `any` in a callback"
  - "You must write `<List<User> ...>` or `u` is untyped"
  - "`u` is typed from the `key` prop"
explain: "The component infers its type parameter from a prop — here `T = User` from `items`. Because `render` is typed `(item: T) => ReactNode`, the inferred `T` makes `u` a `User`. The data and the callback are tied through the one type parameter."
```

## Inference ties the data and the callback together

Because one `T` is shared by `items` and `render`, the compiler checks the callback against the data. Read a field the element does not have, and it is caught — the data proves the type, and the callback must respect it:

```console runnable
$ cat > badlist.tsx <<'EOF'
import type { ReactNode } from "react"

type ListProps<T> = { items: T[]; render: (item: T) => ReactNode }

function List<T>({ items, render }: ListProps<T>) {
  return <ul>{items.map((item, i) => <li key={i}>{render(item)}</li>)}</ul>
}

type User = { id: number; name: string }
const users: User[] = [{ id: 1, name: "Ada" }]

const bad = <List items={users} render={(u) => u.email} />
export { bad }
EOF

$ tsc --noEmit --jsx react-jsx badlist.tsx
badlist.tsx(12,50): error TS2339: Property 'email' does not exist on type 'User'.
```

`TS2339` — `email` is not on `User`. The `items` fixed `T` to `User`, so the `render` callback is checked against `User`, and `u.email` is a typo the compiler catches. A non-generic list typed `items: any[]` would let `u.email` through and crash at runtime; the type parameter is what keeps the link.

## The `<T,>` wrinkle in a `.tsx` file

There is one syntax snag unique to `.tsx`. A bare `<T>` opening an arrow function is ambiguous — it reads as the start of a JSX tag:

```console runnable
$ cat > arrow.tsx <<'EOF'
const identity = <T>(x: T): T => x
export { identity }
EOF

$ tsc --noEmit --jsx react-jsx arrow.tsx
arrow.tsx(1,19): error TS17008: JSX element 'T' has no corresponding closing tag.
arrow.tsx(1,32): error TS1382: Unexpected token. Did you mean `{'>'}` or `&gt;`?
arrow.tsx(3,1): error TS1005: '</' expected.
```

The parser saw `<T>` and went looking for a closing `</T>` — `TS17008` and a cascade. In a plain `.ts` file this would be fine, but in `.tsx` the fix is a **trailing comma**: `<T,>`. The comma tells the parser this is a type parameter list, not a JSX tag:

```console runnable
$ cat > arrow2.tsx <<'EOF'
const identity = <T,>(x: T): T => x
const n = identity(42)
const s = identity("duck")
export { identity, n, s }
EOF

$ tsc --noEmit --jsx react-jsx arrow2.tsx && echo clean
clean
```

`<T,>` compiles, and `identity` is an ordinary generic function — `identity(42)` infers `T` as `number`, `identity("duck")` as `string`. A generic `function` component (`function List<T>(...)`) never has this problem, because a `function` is unambiguous; only the *arrow* form needs the comma. Pick whichever reads better: a `function` declaration for a component, the `<T,>` arrow when you want a generic arrow. Both produce the same generic.

```mistakes
- **Writing a generic arrow as `<T>` in `.tsx`.** It parses as a JSX tag — `TS17008`. Use `<T,>` with the trailing comma, or write it as a `function`.
- **Annotating the callback's parameter by hand.** `render={(u: User) => ...}` throws away the inference. Let `T` flow from `items` and leave `u` unannotated.
- **Falling back to `any[]` for a reusable list.** It compiles but drops every check on the elements. A type parameter keeps the list general *and* typed.
- **Forcing the type argument when inference works.** `<List<User> .../>` is legal but usually redundant — `items={users}` already fixes `T`. Write it only when there is nothing to infer from.
```

## Practice

```task
id: tr-generic-list
title: Build a generic list component
goal: |
  Work in `~/lab/typing-react/genlist`. Write `select.tsx` with a generic component `Select<T>` whose props are `{ options: T[]; label: (opt: T) => string }`, returning a `<select>` of `<option>`s whose text is `label(opt)`. Use it with an array of `{ id: number; title: string }` and `label={(o) => o.title}`.

  Confirm it type-checks and that `o` is correctly typed (so `o.title` is valid).
setup: |
  mkdir -p /home/learner/lab/typing-react/genlist
  cd /home/learner/lab/typing-react/genlist
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Declare the parameter: `function Select<T>({ options, label }: { options: T[]; label: (opt: T) => string })`.'
  - 'Map options to `<option key={...}>{label(opt)}</option>`.'
  - 'Check with `tsc --noEmit --jsx react-jsx select.tsx`.'
checks:
  - name: The generic component type-checks
    run: cd /home/learner/lab/typing-react/genlist && tsc --noEmit --jsx react-jsx select.tsx && echo clean
    expect: clean
  - name: It declares a type parameter
    run: cd /home/learner/lab/typing-react/genlist && grep -q 'Select<T>' select.tsx && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/typing-react/genlist
  cd ~/lab/typing-react/genlist
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > select.tsx <<'EOF'
  function Select<T>({ options, label }: { options: T[]; label: (opt: T) => string }) {
    return (
      <select>
        {options.map((opt, i) => (
          <option key={i}>{label(opt)}</option>
        ))}
      </select>
    )
  }

  type Item = { id: number; title: string }
  const items: Item[] = [{ id: 1, title: "One" }]
  const used = <Select options={items} label={(o) => o.title} />
  export { Select, used }
  EOF
  tsc --noEmit --jsx react-jsx select.tsx && echo clean
```

```task
id: tr-generic-arrow
title: Fix a generic arrow in a tsx file
goal: |
  Still in `~/lab/typing-react/genlist`, write `wrap.tsx` with a generic arrow function `const wrap = <T,>(x: T): T[] => [x]` and use it: `const r = wrap(5)`. Confirm it type-checks — the point is the `<T,>` trailing comma, without which `.tsx` would read `<T>` as a JSX tag.
setup: |
  mkdir -p /home/learner/lab/typing-react/genlist
  cd /home/learner/lab/typing-react/genlist
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Write the type parameter with the trailing comma: `<T,>`.'
  - 'Return `[x]`, typed `T[]`.'
  - 'Check with `tsc --noEmit --jsx react-jsx wrap.tsx`.'
checks:
  - name: The generic arrow type-checks with the trailing comma
    run: cd /home/learner/lab/typing-react/genlist && tsc --noEmit --jsx react-jsx wrap.tsx && echo clean
    expect: clean
  - name: The trailing-comma type parameter is present
    run: cd /home/learner/lab/typing-react/genlist && grep -q '<T,>' wrap.tsx && echo ok
    expect: ok
solution: |
  mkdir -p ~/lab/typing-react/genlist
  cd ~/lab/typing-react/genlist
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
  cat > wrap.tsx <<'EOF'
  const wrap = <T,>(x: T): T[] => [x]
  const r = wrap(5)
  export { wrap, r }
  EOF
  tsc --noEmit --jsx react-jsx wrap.tsx && echo clean
```
