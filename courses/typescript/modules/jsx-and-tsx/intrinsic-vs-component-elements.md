---
id: intrinsic-vs-component-elements
title: "Intrinsic versus component elements"
summary: "The single rule that decides how TypeScript checks a JSX tag is its first letter. A lowercase tag like `<div>` is an *intrinsic* element: the compiler looks it up as a property of `JSX.IntrinsicElements`. A capitalized tag like `<Card>` is a *component* element: the compiler resolves it as an ordinary value in scope — a function or class you defined. This lesson shows both paths and the distinct errors each produces when it goes wrong: a mistyped lowercase tag is a missing property, a lowercased component is a missing *intrinsic*, and a component that is not imported is a missing *name*."
minutes: 24
objectives:
  - "State the rule: lowercase tags are intrinsic, capitalized tags are components"
  - "Explain that a component element resolves to a value in scope"
  - "Diagnose `TS2339` as a lowercase tag missing from `JSX.IntrinsicElements`"
  - "Diagnose `TS2304` as a capitalized tag not in scope"
  - "Avoid the trap of lowercasing a component name"
sources:
  - title: "TypeScript Handbook: JSX — Intrinsic elements"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#intrinsic-elements
  - title: "TypeScript Handbook: JSX — Value-based elements"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#value-based-elements
  - title: "MDN: Grammar and types — identifiers"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Grammar_and_types
resources:
  - title: "React docs: Your first component"
    url: https://react.dev/learn/your-first-component
    kind: docs
    note: "Why React components must start with a capital letter — the same rule TypeScript enforces in the type system, seen from the runtime side."
  - title: "TypeScript Handbook: JSX — Function component"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#function-component
    kind: reference
    note: "How a function is checked when it is used as a component element: its first argument is the props, its return is an element."
---

## The first letter decides everything

When the compiler meets a JSX tag, the case of its first letter sends it down one of two completely different checking paths:

- A **lowercase** tag — `<div>`, `<span>`, `<a>` — is an **intrinsic element**. The compiler looks the name up as a property of the `JSX.IntrinsicElements` interface from the last lesson. These are the built-in tags of the target library.
- A **capitalized** tag — `<Card>`, `<App>`, `<Sidebar>` — is a **component element**. The compiler resolves the name as an ordinary value in scope: a function or class you defined or imported. Its type has to be something usable as a component.

This is not a style convention the linter nags about — it is the actual rule the type checker follows, and it decides which error you get when something is wrong. Define a component and use it correctly and both paths are happy:

```console runnable
$ mkdir -p ~/lab/jsx-and-tsx/elements

$ cd ~/lab/jsx-and-tsx/elements

$ npm install --no-save @types/react @types/react-dom
added 7 packages in 2s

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

`<span>` is intrinsic — found on `JSX.IntrinsicElements`. `<Badge>` is a component — `Badge` is a function in scope whose first parameter is the props, so the compiler checks `label` and `count` against that parameter's type. Both resolve, and the file is clean.

## Lowercasing a component: a missing intrinsic

Now make the classic slip — write the component's name in lowercase:

```console runnable
$ cat > lowered.tsx <<'EOF'
function Badge(props: { label: string; count: number }) {
  return <span>{props.label}: {props.count}</span>
}
const bad = <badge label="msgs" count={3} />
EOF

$ tsc --jsx react-jsx --noEmit lowered.tsx
lowered.tsx(4,14): error TS2339: Property 'badge' does not exist on type 'JSX.IntrinsicElements'.
```

The error is about `JSX.IntrinsicElements`, not about your function. Because `badge` is lowercase, the compiler never looked at your `Badge` function at all — it took the intrinsic path and searched for a built-in tag called `badge`, found none, and reported `TS2339`. The function sitting right above, spelled `Badge`, was invisible to that lookup. When you see "does not exist on type `JSX.IntrinsicElements`" for something you *know* you defined, the fix is almost always a capital letter.

```quiz
id: ivc-lowercase-component
question: "You define `function Menu(...)` and then write `<menu />`. What does the compiler do?"
options:
  - text: "Treats `menu` as an intrinsic tag and looks it up on `JSX.IntrinsicElements`, ignoring your `Menu` function"
    correct: true
  - "Calls your `Menu` function — case does not matter for components"
  - "Warns that `Menu` is unused but renders `<menu>` anyway"
  - "Throws a runtime error only"
explain: "A lowercase tag is always intrinsic. The compiler looks for a built-in `menu` tag and never considers your capitalized `Menu`. (As it happens `<menu>` is a real HTML tag, so you would not get an error here — but it would not be your component.)"
```

## An unknown component: a missing name

The other direction fails differently. Use a capitalized tag whose value is not in scope — forgot the import, misspelled it — and the error is about a missing *name*, not a missing intrinsic:

```console runnable
$ cat > undef.tsx <<'EOF'
const tree = <Sidebar />
EOF

$ tsc --jsx react-jsx --noEmit undef.tsx
undef.tsx(1,15): error TS2304: Cannot find name 'Sidebar'.
```

`TS2304: Cannot find name 'Sidebar'` is the same error you would get from writing `Sidebar()` as a plain function call with no such function defined — because that is essentially what a component element is. The compiler took the value-based path, tried to resolve `Sidebar` as a value, and found nothing. The two errors are a quick diagnostic:

- `TS2339 ... does not exist on type 'JSX.IntrinsicElements'` → a lowercase tag the library does not define (often a component you forgot to capitalize).
- `TS2304: Cannot find name` → a capitalized tag whose value is not imported or defined.

```quiz
id: ivc-two-errors
question: "You get `TS2304: Cannot find name 'Panel'` on `<Panel />`. What is the likely cause?"
options:
  - text: "`Panel` is a component element, resolved as a value, and nothing named `Panel` is in scope — likely a missing import"
    correct: true
  - "`Panel` is not a valid HTML tag"
  - "`Panel` must be lowercase to be a component"
  - "The `JSX.IntrinsicElements` interface is missing"
explain: "A capitalized tag is resolved as a value. `TS2304` means that value is not in scope — you forgot to import or define `Panel`. A missing intrinsic tag would be `TS2339` instead."
```

## Why the split exists

The rule looks arbitrary until you see what it buys. A library like React has a fixed, known set of built-in tags — every HTML and SVG element — and an unbounded, user-defined set of components. Lowercase names map cleanly to the first set because HTML tags are lowercase; capitalized names map to the second because that is the JavaScript convention for a constructor-like value. One lexical rule, the first letter, lets the compiler route every tag to the right checker with no ambiguity and no configuration. It is the same split you will lean on when typing props and children, where a component's props are checked through its function parameter while an intrinsic tag's attributes come from `JSX.IntrinsicElements`.

```mistakes
- **Lowercasing a component.** `<myCard />` is read as an intrinsic tag, and your `MyCard` function is ignored. The `TS2339` points at `JSX.IntrinsicElements`, which is the tell. Capitalize it.
- **Reading `TS2304` on a tag as a type problem.** It is a plain "name not in scope" error — usually a missing import. Import or define the component.
- **Assuming case is cosmetic.** It is the rule the checker follows. Lowercase is intrinsic, uppercase is a value; there is no third option.
```

## Practice

```task
id: ivc-fix-the-case
title: Fix a lowercased component
goal: |
  Work in `~/lab/jsx-and-tsx/elements`. Write `greeting.tsx` with a component `Greeting` that takes `props: { who: string }` and returns `<p>Hello, {props.who}</p>`, and a `const view` that renders `<Greeting who="world" />` — capitalized correctly. Confirm it type-checks under the automatic runtime.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/elements
  cd /home/learner/lab/jsx-and-tsx/elements && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'The component name and the tag must both be capitalized: `Greeting`.'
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
title: Provoke the intrinsic-not-found error
goal: |
  Still in `~/lab/jsx-and-tsx/elements`, write `slip.tsx` that defines a component `Row` and then deliberately uses it lowercased as `<row />`. Capture the compiler error into a file and confirm it mentions `JSX.IntrinsicElements`.

  (The file is meant NOT to type-check — the check proves the error is the intrinsic one, `TS2339`.)
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/elements
  cd /home/learner/lab/jsx-and-tsx/elements && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'Define `function Row(props: { id: number }) { ... }`, then write `<row id={1} />`.'
  - 'Redirect the compiler output: `tsc --jsx react-jsx --noEmit slip.tsx > err.txt 2>&1 || true`.'
  - 'Grep `err.txt` for `JSX.IntrinsicElements`.'
checks:
  - name: The error is the intrinsic-not-found one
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
