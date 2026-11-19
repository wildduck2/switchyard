---
id: how-jsx-is-typed
title: "How JSX is typed"
summary: "When the compiler reads a JSX element, it does not guess. It consults a namespace with the special name `JSX`, and everything about how your tags are checked lives inside it. `JSX.Element` is the type that every JSX expression has. `JSX.IntrinsicElements` is the catalog that says which lowercase tags exist and what attributes each one takes, which is why an unknown tag is a real type error. This lesson looks at that namespace directly, at where it comes from, at what `JSX.Element` and `JSX.IntrinsicElements` are and at how the compiler decides which `JSX` namespace to use."
minutes: 25
objectives:
  - "Explain that the compiler type-checks JSX through a namespace named `JSX`"
  - "Identify `JSX.Element` as the type of every JSX expression"
  - "Read the attributes of an intrinsic tag from `JSX.IntrinsicElements`"
  - "Recognize `TS2339` on a tag as a name that `JSX.IntrinsicElements` does not have"
  - "Describe how the automatic runtime picks the `JSX` namespace from the import source"
sources:
  - title: "TypeScript Handbook: JSX, The JSX Namespace"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#the-jsx-namespace
  - title: "TypeScript Handbook: JSX, Type Checking"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#type-checking
  - title: "MDN: HTML elements reference"
    url: https://developer.mozilla.org/en-US/docs/Web/HTML/Element
resources:
  - title: "TypeScript Handbook: JSX, Intrinsic Elements"
    url: https://www.typescriptlang.org/docs/handbook/jsx.html#intrinsic-elements
    kind: docs
    note: "The rule that a lowercase tag is looked up as a property of `JSX.IntrinsicElements` and an uppercase one is resolved as a value in scope. The next lesson builds on this split."
  - title: "DefinitelyTyped: the React types"
    url: https://github.com/DefinitelyTyped/DefinitelyTyped/tree/master/types/react
    kind: reference
    note: "The source of the `JSX` namespace that you use when you install the React types, with the declarations that list every intrinsic tag and its attributes."
---

## A specially named namespace

TypeScript does not have JSX built into the language the way it has `string` or `number`. Instead, when it reads a JSX element, it looks up a namespace that must be named `JSX`, and it reads the answer to every question from there. That covers what type an element has, which tags are allowed and what attributes each tag takes. The library that you target supplies the namespace, `@types/react` for React, which is why installing those types made JSX type-check in the previous lesson.

You can use that namespace yourself. With the React types installed, `React.JSX` is the namespace that the automatic runtime uses, and its members are ordinary types that you can name:

```console runnable
$ mkdir -p ~/lab/jsx-and-tsx/typed

$ cd ~/lab/jsx-and-tsx/typed

$ npm install --no-save @types/react @types/react-dom
up to date, audited 4 packages in 678ms

found 0 vulnerabilities

$ cat > ns.tsx <<'EOF'
import * as React from "react"

// A JSX expression has the type React.JSX.Element
const heading: React.JSX.Element = <h1>Title</h1>

// An intrinsic tag's attributes come from React.JSX.IntrinsicElements
type AnchorProps = React.JSX.IntrinsicElements["a"]
const href: AnchorProps["href"] = "/home"

export { heading, href }
EOF

$ tsc --jsx react-jsx --noEmit ns.tsx

$ echo "exit $?"
exit 0
```

The previous lesson already installed these packages into `~/lab/node_modules`, so npm reports `up to date`. If you start with this lesson, you see the `added 3 packages` line instead.

Both annotations type-check. `React.JSX.Element` is a real type that you can annotate with, and `React.JSX.IntrinsicElements["a"]` is the type of the attributes that an `<a>` tag accepts. Indexing it by `"href"` gives the type of the `href` attribute, a `string`. All of JSX checking reads from this one namespace.

## JSX.Element: the type of an element

Every JSX expression, such as `<h1>Hi</h1>`, `<Card />` or a fragment, has the same type, `JSX.Element`. You can prove it by assigning one to the wrong type and reading the error:

```console runnable
$ cat > eltype.tsx <<'EOF'
const el = <section id="main" />
const n: number = el
EOF

$ tsc --jsx react-jsx --noEmit eltype.tsx
eltype.tsx(2,7): error TS2322: Type 'Element' is not assignable to type 'number'.
```

The error points at `(2,7)`, the name `n`, and reports the type of `el` as `Element`. That is `JSX.Element`, printed with its short name. This is why a function that returns JSX is typed as returning `JSX.Element`, or `ReactElement` in React. It is also why you can store a piece of UI in a variable and pass it around, because it is a value of a known type.

```quiz
id: hjt-element-type
question: "What is the type of the expression `<h1>Hello</h1>` in a `.tsx` file?"
options:
  - text: "`JSX.Element`, because every JSX expression has this one type"
    correct: true
  - "`string`, because it renders to HTML text"
  - "`HTMLHeadingElement`, because it is the DOM type for an `h1`"
  - "`any`, because the type is not known until it is rendered"
explain: "The type of a JSX expression is `JSX.Element`, taken from the `JSX` namespace. It is not the DOM element type and not a string. It describes an element that the runtime will later turn into something real."
```

## JSX.IntrinsicElements: the catalog of tags

The reason why `<h1>` is allowed but `<notatag>` is not comes down to one interface, `JSX.IntrinsicElements`. It has a property for every lowercase tag that the library knows, and the type of each property is the attributes of that tag. A tag that is not a property of it does not exist as far as the checker is concerned:

```console runnable
$ cat > bad.tsx <<'EOF'
const wrong = <notatag>hi</notatag>
EOF

$ tsc --jsx react-jsx --noEmit bad.tsx
bad.tsx(1,15): error TS2339: Property 'notatag' does not exist on type 'JSX.IntrinsicElements'.
bad.tsx(1,26): error TS2339: Property 'notatag' does not exist on type 'JSX.IntrinsicElements'.
```

The error appears twice, at `(1,15)` for the opening `<notatag>` and at `(1,26)` for the closing `</notatag>`. `TS2339` is the ordinary error for a missing property, the same one that you get when you read a missing property from any object. That is what is happening here, because `notatag` is not a property of the `JSX.IntrinsicElements` interface. When you write `<div>`, the compiler finds `div` on that interface, reads its attribute type and checks the attributes that you passed against it. That is the whole mechanism, and the next lesson, on intrinsic and component elements, builds on the rule about lowercase and uppercase names that follows from it.

## Which JSX namespace the compiler uses

There is not always a single global `JSX` namespace. Under the automatic runtime, the compiler finds the namespace through the *import source*. When `jsx` is `react-jsx`, the compiler reads `jsxImportSource`, which is `react` by default, and looks for the `JSX` namespace exported from the `jsx-runtime` of that package. That is why the React types expose `React.JSX` instead of relying on one global. Different parts of a program could target different JSX libraries, each with its own namespace.

In the classic `react` mode, the compiler looks for `JSX` inside the factory namespace, `React`, so it finds `React.JSX` through the `React` import, and it falls back to a global `JSX` only if there is one. The current React types declare no global `JSX`, which is why classic code without `import React` fails with `TS7026` as well as `TS2874`. You rarely have to think about this, because once you install the types and set the mode, the compiler finds the right namespace. It does explain why the error messages talk about `JSX.IntrinsicElements` as though it were a fixed, well-known name, because to the compiler it is one.

```quiz
id: hjt-unknown-tag
question: "Why is `<notatag>hi</notatag>` the error `TS2339: Property 'notatag' does not exist on type 'JSX.IntrinsicElements'`?"
options:
  - text: "`notatag` is not a property of `JSX.IntrinsicElements`, because lowercase tags are looked up there"
    correct: true
  - "`notatag` is a reserved word, because JSX reserves unknown tags"
  - "The tag is missing a `className` attribute, because every tag needs one"
  - "The tag is lowercase, because JSX tags must be uppercase"
explain: "`JSX.IntrinsicElements` is an interface whose properties are the known lowercase tags. A tag that is not a property of it produces the ordinary error for a missing property, `TS2339`."
```

```mistakes
- **Thinking that JSX is built into TypeScript.** It is not. The compiler reads everything about JSX from a namespace named `JSX`, which a types package such as `@types/react` supplies. Without the types, there is no checking.
- **Expecting a JSX element to have a DOM node type.** `<h1>` has type `JSX.Element`, not `HTMLHeadingElement`. The DOM type comes later, when the element is rendered, and the JSX type describes the element before that.
- **Reading `TS2339` on a tag as a syntax error.** It is a type error, because the tag is not a property of `JSX.IntrinsicElements`. Either the tag is misspelled, or it is a component that should be capitalized.
```

## Practice

```task
id: hjt-intrinsic-attr
title: Read an attribute type from the namespace
goal: |
  Work in `~/lab/jsx-and-tsx/typed`. Write `probe.ts`, a plain `.ts` file with no JSX in it. Declare a type alias `InputProps = React.JSX.IntrinsicElements["input"]` and a `const t: InputProps["type"]` assigned the string `"password"`. It type-checks, because the `type` attribute of an `<input>` accepts that string.

  One check runs `tsc --jsx react-jsx --noEmit probe.ts`, which must report no errors.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/typed
  cd /home/learner/lab/jsx-and-tsx/typed && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'Import the namespace with `import * as React from "react"`.'
  - 'Index the interface by the tag name, as in `React.JSX.IntrinsicElements["input"]`.'
  - 'Then index that by `"type"` to get the attribute type.'
checks:
  - name: The attribute type resolves and type-checks
    run: cd /home/learner/lab/jsx-and-tsx/typed && tsc --jsx react-jsx --noEmit probe.ts && echo clean
    expect: clean
solution: |
  cd ~/lab/jsx-and-tsx/typed
  cat > probe.ts <<'EOF'
  import * as React from "react"
  type InputProps = React.JSX.IntrinsicElements["input"]
  const t: InputProps["type"] = "password"
  export { t }
  EOF
  tsc --jsx react-jsx --noEmit probe.ts
```

```task
id: hjt-element-value
title: Store an element in a typed variable
goal: |
  Work in `~/lab/jsx-and-tsx/typed`. Write `store.tsx` that assigns a JSX element to a variable annotated `React.JSX.Element` and exports the variable. The lab installs only the React types, not React itself, so this task type-checks the file and does not run it.

  One check runs `tsc --jsx react-jsx --noEmit store.tsx`, which must report no errors.
setup: |
  mkdir -p /home/learner/lab/jsx-and-tsx/typed
  cd /home/learner/lab/jsx-and-tsx/typed && npm install --no-save --no-fund --no-audit @types/react @types/react-dom >/dev/null 2>&1
hints:
  - 'Annotate the variable `const box: React.JSX.Element = <div />`.'
  - 'Import React with `import * as React from "react"`.'
  - 'The check compiles with `tsc --jsx react-jsx --noEmit`.'
checks:
  - name: The element assignment type-checks against JSX.Element
    run: cd /home/learner/lab/jsx-and-tsx/typed && tsc --jsx react-jsx --noEmit store.tsx && echo clean
    expect: clean
solution: |
  cd ~/lab/jsx-and-tsx/typed
  cat > store.tsx <<'EOF'
  import * as React from "react"
  const box: React.JSX.Element = <div id="box" />
  export { box }
  EOF
  tsc --jsx react-jsx --noEmit store.tsx
```
