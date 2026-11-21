---
id: intrinsic-vs-component-elements
title: "Intrinsic versus component elements"
summary: "The one rule that decides how TypeScript checks a JSX tag is its first letter. A lowercase tag such as `<div>` is an intrinsic element, and the compiler looks it up as a property of `JSX.IntrinsicElements`. A capitalized tag such as `<Card>` is a component element, and the compiler resolves it as an ordinary value in scope, a function or class that you defined. This lesson shows both paths and the different errors that each one produces when it goes wrong. A mistyped lowercase tag and a component written in lowercase are both missing intrinsic tags, and a component that is not imported is a missing name."
minutes: 24
objectives:
  - "State the rule that lowercase tags are intrinsic and capitalized tags are components"
  - "Explain that a component element resolves to a value in scope"
  - "Diagnose `TS2339` as a lowercase tag missing from `JSX.IntrinsicElements`"
  - "Diagnose `TS2304` as a capitalized tag not in scope"
  - "Avoid the trap of lowercasing a component name"
sources:
  - title: "TypeScript Handbook: JSX, Intrinsic Elements"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#intrinsic-elements
  - title: "TypeScript Handbook: JSX, Value-based Elements"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#value-based-elements
  - title: "MDN: Grammar and types"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Grammar_and_types
resources:
  - title: "React docs: Your First Component"
    url: https://react.dev/learn/your-first-component
    kind: docs
    note: "Why React components must start with a capital letter. It is the same rule that TypeScript enforces in the type system, seen from the runtime side."
  - title: "TypeScript Handbook: JSX, Function Component"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#function-component
    kind: reference
    note: "How a function is checked when it is used as a component element. Its first argument is the props, and it returns an element."
---

## The first letter decides everything

When the compiler meets a JSX tag, the case of its first letter sends it down one of two separate checking paths:

- A lowercase tag, such as `<div>`, `<span>` or `<a>`, is an *intrinsic element*. The compiler looks the name up as a property of the `JSX.IntrinsicElements` interface from the last lesson. These are the built-in tags of the target library.
- A capitalized tag, such as `<Card>`, `<App>` or `<Sidebar>`, is a *component element*. The compiler resolves the name as an ordinary value in scope, a function or class that you defined or imported. Its type has to be something usable as a component.

This is not a style rule that a linter enforces. It is the rule that the type checker follows, and it decides which error you get when something is wrong. Define a component and use it correctly, and both paths succeed:

```console runnable
$ mkdir -p ~/lab/jsx-and-tsx/elements

$ cd ~/lab/jsx-and-tsx/elements

$ npm install --no-save @types/react @types/react-dom
up to date, audited 4 packages in 678ms

found 0 vulnerabilities

$ cat > ok.tsx <<'EOF'
function Badge(props: { label: string; count: number }) {
  return <span>{props.label}: {props.count}</span>
}
const good = <Badge label="msgs" count={3} />
export { good }
EOF

$ tsc --jsx react-jsx --noEmit ok.tsx

$ echo "exit $?"
exit 0
```

As in the previous lesson, npm reports `up to date` when the packages are already in `~/lab/node_modules`. `<span>` is intrinsic, found on `JSX.IntrinsicElements`. `<Badge>` is a component. `Badge` is a function in scope whose first parameter is the props, so the compiler checks `label` and `count` against the type of that parameter. Both resolve, and the file is clean.

## A component in lowercase is a missing intrinsic

Now make the common slip, and write the name of the component in lowercase:

```console runnable
$ cat > lowered.tsx <<'EOF'
function Badge(props: { label: string; count: number }) {
  return <span>{props.label}: {props.count}</span>
}
const bad = <badge label="msgs" count={3} />
EOF

$ tsc --jsx react-jsx --noEmit lowered.tsx
lowered.tsx(4,13): error TS2339: Property 'badge' does not exist on type 'JSX.IntrinsicElements'.
```

The error points at `(4,13)`, the `<` of `<badge` on line 4, and it is about `JSX.IntrinsicElements`, not about your function. Because `badge` is lowercase, the compiler never looked at your `Badge` function. It took the intrinsic path, searched for a built-in tag called `badge`, found none and reported `TS2339`. The function right above, spelled `Badge`, was invisible to that lookup. When you see "does not exist on type `JSX.IntrinsicElements`" for something that you know you defined, the fix is almost always a capital letter.

```quiz
id: ivc-lowercase-component
question: "You define `function Menu(...)` and then write `<menu />`. What does the compiler do?"
options:
  - text: "It looks `menu` up on `JSX.IntrinsicElements` and ignores your `Menu` function, because a lowercase tag is intrinsic"
    correct: true
  - "It calls your `Menu` function, because case does not matter for components"
  - "It warns that `Menu` is unused, because the names differ in case"
  - "It leaves the tag for runtime, because the compiler does not check tags"
explain: "A lowercase tag is always intrinsic. The compiler looks for a built-in `menu` tag and never considers your capitalized `Menu`. `<menu>` happens to be a real HTML tag, so you would get no error here, but the element would not be your component."
```

## An unknown component: a missing name

The other direction fails differently. Use a capitalized tag whose value is not in scope, because you forgot the import or misspelled the name, and the error is about a missing name, not a missing intrinsic:

```console runnable
$ cat > undef.tsx <<'EOF'
const tree = <Sidebar />
EOF

$ tsc --jsx react-jsx --noEmit undef.tsx
undef.tsx(1,15): error TS2304: Cannot find name 'Sidebar'.
```

The error points at `(1,15)`, the name `Sidebar` after the `<`. `TS2304: Cannot find name 'Sidebar'` is the same error that you would get from a plain call to `Sidebar()` with no such function defined, because a component element works much like that call. The compiler took the path for values, tried to resolve `Sidebar` as a value and found nothing. The two errors make a quick diagnosis:

- `TS2339 ... does not exist on type 'JSX.IntrinsicElements'` means a lowercase tag that the library does not define, often a component that you forgot to capitalize.
- `TS2304: Cannot find name` means a capitalized tag whose value is not imported or defined.

```quiz
id: ivc-two-errors
question: "You get `TS2304: Cannot find name 'Panel'` on `<Panel />`. What is the likely cause?"
options:
  - text: "A missing import, because `Panel` is resolved as a value and nothing named `Panel` is in scope"
    correct: true
  - "An invalid tag, because `Panel` is not an HTML tag"
  - "The wrong case, because a component must be lowercase"
  - "Missing types, because the `JSX.IntrinsicElements` interface does not exist"
explain: "A capitalized tag is resolved as a value. `TS2304` means that the value is not in scope, because you forgot to import or define `Panel`. A missing intrinsic tag would be `TS2339` instead."
```

## Why the split exists

The rule looks arbitrary until you see what it gives you. A library such as React has a fixed, known set of built-in tags, every HTML and SVG element, and an open set of components that users define. Lowercase names map cleanly to the first set, because HTML tags are lowercase. Capitalized names map to the second, because that is the JavaScript convention for a value that works like a constructor. One rule about the first letter lets the compiler send every tag to the right checker with no ambiguity and no configuration. You use the same split when typing props and children, where the props of a component are checked through its function parameter, while the attributes of an intrinsic tag come from `JSX.IntrinsicElements`.

```mistakes
- **Writing a component in lowercase.** `<myCard />` is read as an intrinsic tag, and your `MyCard` function is ignored. The `TS2339` names `JSX.IntrinsicElements`, which gives it away. Capitalize the name.
- **Reading `TS2304` on a tag as a type problem.** It is a plain error for a name that is not in scope, usually a missing import. Import or define the component.
- **Assuming that case is cosmetic.** It is the rule that the checker follows. Lowercase is intrinsic, and uppercase is a value. There is no third option.
```

## Practice

```task
id: ivc-fix-the-case
title: Fix a lowercased component
goal: |
  Work in `~/lab/jsx-and-tsx/elements`. Write `greeting.tsx` with a component `Greeting` that takes `props: { who: string }` and returns `<p>Hello, {props.who}</p>`. Add a `const view` that renders `<Greeting who="world" />`, capitalized correctly.

  One check runs `tsc --jsx react-jsx --noEmit greeting.tsx`, which must report no errors, and looks for `<Greeting` in `greeting.tsx`.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/elements
  cd /home/learner/lab/jsx-and-tsx/elements && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'The name of the component and the tag must both be capitalized, as in `Greeting`.'
  - 'A component is a function whose first parameter is the props object.'
  - 'Type-check with `tsc --jsx react-jsx --noEmit greeting.tsx`.'
checks:
  - name: The component renders and type-checks
    run: cd /home/learner/lab/jsx-and-tsx/elements && tsc --jsx react-jsx --noEmit greeting.tsx && grep -q '<Greeting' greeting.tsx && echo ok
    expect: ok
solution: |
  cd ~/lab/jsx-and-tsx/elements
  cat > greeting.tsx <<'EOF'
  function Greeting(props: { who: string }) {
    return <p>Hello, {props.who}</p>
  }
  const view = <Greeting who="world" />
  export { view }
  EOF
  tsc --jsx react-jsx --noEmit greeting.tsx
```

```task
id: ivc-provoke-2339
title: Cause the missing intrinsic error
goal: |
  Work in `~/lab/jsx-and-tsx/elements`. Write `slip.tsx` that defines a component `Row` and then uses it in lowercase, as `<row />`, on purpose. Save the compiler output to `err.txt`.

  The file is meant to fail the type check. One check runs `tsc --jsx react-jsx --noEmit slip.tsx` into `err.txt` and looks there for the `TS2339` text `does not exist on type 'JSX.IntrinsicElements'`.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/elements
  cd /home/learner/lab/jsx-and-tsx/elements && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'Define `function Row(props: { id: number }) { ... }`, then write `<row id={1} />`.'
  - 'Redirect the compiler output with `tsc --jsx react-jsx --noEmit slip.tsx > err.txt 2>&1 || true`.'
  - 'Search `err.txt` for `JSX.IntrinsicElements` with `grep`.'
checks:
  - name: The error is the missing intrinsic one
    run: 'cd /home/learner/lab/jsx-and-tsx/elements && tsc --jsx react-jsx --noEmit slip.tsx > err.txt 2>&1 || true; grep -q "does not exist on type .JSX.IntrinsicElements." err.txt && echo ok'
    expect: ok
solution: |
  cd ~/lab/jsx-and-tsx/elements
  cat > slip.tsx <<'EOF'
  function Row(props: { id: number }) {
    return <li>{props.id}</li>
  }
  const bad = <row id={1} />
  export { bad }
  EOF
  tsc --jsx react-jsx --noEmit slip.tsx > err.txt 2>&1 || true
  cat err.txt
```
