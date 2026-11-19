---
id: generic-components
title: Generic components
summary: "A generic component is a component with a type parameter, such as a `List<T>` that renders items of any type. It infers that type from the `items` that you pass, so the render callback receives a correctly typed element with no annotation. This lesson writes one and watches inference tie the data and the callback together, so a wrong field is caught. It also meets the one syntax problem that `.tsx` causes. A bare `<T>` on an arrow function reads as a JSX tag, so a generic arrow needs the trailing comma in `<T,>`."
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
  - title: "React TypeScript Cheatsheet: Generic Components"
    url: https://react-typescript-cheatsheet.netlify.app/docs/advanced/patterns_by_usecase/#generic-components
    kind: reference
    note: "The pattern for generic components, with the caveat about `<T,>` on arrows and when a generic list is worth it."
  - title: "TypeScript Handbook: Generic Parameter Defaults"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-parameter-defaults
    kind: docs
    note: "Part of the generics chapter that this lesson builds on. The type parameter of a component follows the same rules as the type parameter of a function."
---

## A component generic over its data

Some components, such as a list, a table or a dropdown, do not care what type their data is, and they render whatever you give them. Make the data type a type parameter, and the component works over any type while keeping it checked. This is the generics of [[generics]], put on a component:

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

`List<T>` declares a type parameter `T`, and its props are `ListProps<T>`, an array of `T` and a `render` callback from a `T` to something renderable. At the use site, `<List items={users} render={(u) => u.name} />`, you wrote no type argument, and it still checks. The compiler inferred `T` as `User` from `items={users}`, and that flowed into `render`, so `u` is a `User` and `u.name` is valid. One component works for any element type and stays fully typed.

```quiz
id: tr-generic-infer
question: "In `<List items={users} render={(u) => u.name} />` where `List<T>` is generic, how does `u` get the type `User`?"
options:
  - text: "Through inference, because `T` is inferred as `User` from `items={users}` and flows into `render`"
    correct: true
  - "It does not, because `u` is always `any` in a callback"
  - "Through an explicit argument, because you must write `<List<User> ...>`"
  - "Through the `key` prop, because React types callbacks from it"
explain: "The component infers its type parameter from a prop, here `T = User` from `items`. Because `render` is typed `(item: T) => ReactNode`, the inferred `T` makes `u` a `User`. The one type parameter ties the data and the callback together."
```

## Inference ties the data and the callback together

Because `items` and `render` share one `T`, the compiler checks the callback against the data. Read a field that the element does not have, and the compiler catches it. The data fixes the type, and the callback must respect it:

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

The error at `(12,50)`, the property `email`, is `TS2339`, because `email` is not on `User`. The `items` fixed `T` to `User`, so the `render` callback is checked against `User`, and the compiler catches the typo `u.email`. A list without a type parameter, typed `items: any[]`, would let `u.email` through and fail at runtime. The type parameter is what keeps the link.

## The comma in `<T,>` in a `.tsx` file

There is one syntax problem unique to `.tsx`. A bare `<T>` at the start of an arrow function is ambiguous, because it reads as the start of a JSX tag:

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

The parser saw `<T>` and went looking for a closing `</T>`. `TS17008` at `(1,19)` points at the `T` that it read as a tag name. `TS1382` at `(1,32)` is the `>` of `=>`, which the parser now reads as text inside the element, where a bare `>` is not allowed. `TS1005` at `(3,1)` is the end of the file, where the parser gave up looking for `</T>`. In a plain `.ts` file, this line would be fine. In `.tsx`, the fix is a trailing comma, as in `<T,>`. The comma tells the parser that this is a type parameter list, not a JSX tag:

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

`<T,>` compiles, and `identity` is an ordinary generic function. `identity(42)` infers `T` as `number`, and `identity("duck")` infers it as `string`. A generic `function` component, such as `function List<T>(...)`, never has this problem, because the `function` keyword makes the `<T>` unambiguous. Only the arrow form needs the comma. Pick whichever reads better, a `function` declaration for a component or the `<T,>` arrow when you want a generic arrow. Both produce the same generic.

```mistakes
- **Writing a generic arrow as `<T>` in `.tsx`.** It parses as a JSX tag, and you get `TS17008`. Use `<T,>` with the trailing comma, or write it as a `function`.
- **Annotating the parameter of the callback by hand.** `render={(u: User) => ...}` repeats what inference already gives you. Let `T` flow from `items`, and leave `u` unannotated.
- **Falling back to `any[]` for a reusable list.** It compiles but drops every check on the elements. A type parameter keeps the list both general and typed.
- **Forcing the type argument when inference works.** `<List<User> .../>` is legal but usually redundant, because `items={users}` already fixes `T`. Write it only when there is nothing to infer from.
```

## Practice

```task
id: tr-generic-list
title: Build a generic list component
goal: |
  Work in `~/lab/typing-react/genlist`. Write `select.tsx` with a generic component `Select<T>` whose props are `{ options: T[]; label: (opt: T) => string }` and that returns a `<select>` of `<option>` elements whose text is `label(opt)`. Use it with an array of `{ id: number; title: string }` and `label={(o) => o.title}`. The file type-checks only if `o` is inferred correctly, so that `o.title` is valid.

  One check runs `tsc --noEmit --jsx react-jsx select.tsx`, which must report no errors. Another looks for `Select<T>` in `select.tsx`.
setup: |
  mkdir -p /home/learner/lab/typing-react/genlist
  cd /home/learner/lab/typing-react/genlist
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Declare the parameter, as in `function Select<T>({ options, label }: { options: T[]; label: (opt: T) => string })`.'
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
  Work in `~/lab/typing-react/genlist`. Write `wrap.tsx` with a generic arrow function `const wrap = <T,>(x: T): T[] => [x]`, and use it as `const r = wrap(5)`. The point is the trailing comma in `<T,>`, without which `.tsx` would read `<T>` as a JSX tag.

  One check runs `tsc --noEmit --jsx react-jsx wrap.tsx`, which must report no errors. Another looks for `<T,>` in `wrap.tsx`.
setup: |
  mkdir -p /home/learner/lab/typing-react/genlist
  cd /home/learner/lab/typing-react/genlist
  npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1 || true
hints:
  - 'Write the type parameter with the trailing comma, as `<T,>`.'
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
