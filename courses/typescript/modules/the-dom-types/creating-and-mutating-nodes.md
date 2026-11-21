---
id: creating-and-mutating-nodes
title: Creating and mutating nodes
summary: "`document.createElement` is typed like `querySelector`. Pass a known tag name, and you get the specific element of that tag, so `createElement(\"a\")` is an `HTMLAnchorElement` and not a generic node. Its own properties, such as `href`, are available at once, and a property from another tag is caught. This lesson builds nodes with the typed APIs, setting `href`, `textContent`, `classList`, `dataset` and `setAttribute`, and then assembles a tree with `append`. It also shows the payoff, where the compiler rejects `href` on a `<div>`, and the one place where the types stay loose, `dataset`."
minutes: 24
objectives:
  - "Create an element with a specific type with `document.createElement`"
  - "Set properties of a specific tag, such as `href`, with no cast"
  - "Use `textContent`, `classList`, `dataset` and `setAttribute` with their types"
  - "Assemble a node tree with `append`"
  - "Rely on the element type to catch a property that belongs to a different tag"
sources:
  - title: "MDN: Document.createElement"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Document/createElement
  - title: "MDN: Element.append"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Element/append
  - title: "MDN: HTMLElement.dataset"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTMLElement/dataset
resources:
  - title: "MDN: Element.classList"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Element/classList
    kind: docs
    note: "The typed `DOMTokenList` for class names, with `add`, `remove` and `toggle`. This lesson uses it to set a class on a new element."
  - title: "MDN: Element.setAttribute"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Element/setAttribute
    kind: reference
    note: "The general attribute setter. It takes two strings, so unlike a typed property, it does not catch a misspelled attribute name. This lesson notes that trade-off."
---

## createElement returns a specific element

Like `querySelector`, `createElement` has overloads keyed on the tag name, so a known tag gives you its specific element type, not a generic `Node` or `Element`. Try three:

```console runnable
$ mkdir -p ~/lab/the-dom-types/nodes

$ cd ~/lab/the-dom-types/nodes

$ cat > reveal.ts <<'EOF'
const a: number = document.createElement("a")
const b: number = document.createElement("input")
const c: number = document.createElement("div")
EOF

$ tsc --noEmit reveal.ts
reveal.ts(1,7): error TS2322: Type 'HTMLAnchorElement' is not assignable to type 'number'.
reveal.ts(2,7): error TS2322: Type 'HTMLInputElement' is not assignable to type 'number'.
reveal.ts(3,7): error TS2322: Type 'HTMLDivElement' is not assignable to type 'number'.
```

Each error points at the name on its line, at column 7. `createElement("a")` is an `HTMLAnchorElement`, `createElement("input")` an `HTMLInputElement` and `createElement("div")` an `HTMLDivElement`. Unlike a query, there is no `| null`, because `createElement` always returns an element. So you have the specific type at once, with every property that the tag has. A name that is not a known tag, such as `createElement("my-widget")`, gives the general `HTMLElement`.

## Build and mutate with the typed APIs

Because the element has a specific type, its own properties are available at once, such as `href` on an anchor with no cast. The shared APIs for changing an element are typed too:

```console runnable
$ cat > build.ts <<'EOF'
const link = document.createElement("a")
link.href = "https://example.com"
link.textContent = "Example"
link.classList.add("external")
link.dataset.role = "nav"
link.setAttribute("target", "_blank")

const list = document.createElement("ul")
const item = document.createElement("li")
item.textContent = "First"
list.append(item)
document.body.append(list)
EOF

$ tsc --noEmit build.ts

$ echo "exit $?"
exit 0
```

Each line is typed:

- `link.href` is a `string` property of `HTMLAnchorElement`, available with no assertion.
- `link.textContent` is a `string` on every element. The base `Node` types it `string | null`, because a node such as the document itself has no text content, but an element always has a string.
- `link.classList.add("external")` works because `classList` is a typed `DOMTokenList`, so `add`, `remove` and `toggle` are checked.
- `link.dataset.role = "nav"` sets a `data-*` attribute, here `data-role`, through `dataset`.
- `link.setAttribute("target", "_blank")` is the general setter, which takes two strings.
- `list.append(item)` type-checks because `append` accepts nodes and strings, so building a tree is typed.

```quiz
id: cmn-createelement-type
question: "What is the type of `document.createElement(\"a\")`?"
options:
  - text: "`HTMLAnchorElement`, because the tag name selects the specific element type, with no `| null`"
    correct: true
  - "`Element | null`, because the element might not be created"
  - "`HTMLElement`, because `createElement` returns the general element type"
  - "`Node`, because a new element is not in the page yet"
explain: "`createElement` has overloads keyed on the literal tag name, so `\"a\"` resolves to `HTMLAnchorElement`. Because it always returns an element, there is no `| null`, unlike a query, which can miss."
```

## The payoff: wrong properties are caught

The specific type is more than a convenience, because it is also a guard. Use a property that belongs to a different tag, and the compiler stops you, because it knows what kind of element you made:

```console runnable
$ cat > wrong.ts <<'EOF'
const box = document.createElement("div")
box.href = "https://example.com"
EOF

$ tsc --noEmit wrong.ts
wrong.ts(2,5): error TS2339: Property 'href' does not exist on type 'HTMLDivElement'.
```

The error points at `(2,5)`, the word `href` on line 2. A `<div>` has no `href`, so `box.href` is `TS2339`. Without the types, the line would run in the browser and add a useless `href` property to the element, and the link that you meant to build would never exist. The type of the tag catches it as you type.

## Where the types stay loose: dataset

One API is loose on purpose, and it is `dataset`. It is typed as a `DOMStringMap`, an index signature from `string` to `string | undefined`, so any `data-*` name type-checks. The compiler cannot know which `data-` attributes your markup defines:

```console runnable
$ cat > data.ts <<'EOF'
const el = document.createElement("section")
el.dataset.anythingGoesHere = "yes"
const value: string | undefined = el.dataset.somethingElse
console.log(value)
EOF

$ tsc --noEmit data.ts

$ echo "exit $?"
exit 0
```

Both `dataset` names type-check even though neither is declared anywhere, and a read is `string | undefined`, because the attribute may be absent. That looseness is the right choice for an open set of attributes, but it means that a typo in a `dataset` key is not caught, unlike a real typed property. When the set of data attributes matters, model it with your own type and assign through that.

```quiz
id: cmn-dataset-loose
question: "Why does `el.dataset.anyNameAtAll = \"x\"` type-check for any name, when `el.href` on a `<div>` does not?"
options:
  - text: "Any key is allowed on `dataset`, because it is a `DOMStringMap` with an index signature"
    correct: true
  - "Any key is allowed, because `dataset` is typed `any`"
  - "Any key is allowed, because `data-*` attributes are checked at runtime instead"
  - "Any key is allowed, because of a compiler bug"
explain: "`dataset` is typed as an index signature from `string` to `string | undefined`, so every key is valid and a read is possibly `undefined`. Declared properties such as `href` are checked against the specific element type, and they exist only on the tags that have them, which is why a wrong one is caught."
```

```mistakes
- **Casting the result of `createElement`.** It already has the specific type, so `createElement("a")` is an `HTMLAnchorElement`. An `as` there adds nothing.
- **Expecting `textContent` to be `string` on any node.** It is `string` on an element, but `string | null` on a plain `Node` and `null` on the document. Reading it from a value typed `Node` needs a `null` check.
- **Trusting `dataset` to catch typos.** Its index signature accepts any key, so a misspelled `data-` name compiles. Model the attributes with a real type when they matter.
- **Using `setAttribute` where a typed property exists.** `el.setAttribute("href", url)` works, but both arguments are unchecked strings. `el.href = url` on an anchor is typed and catches a wrong element.
```

## Practice

```task
id: cmn-build-link
title: Build a typed anchor
goal: |
  Work in `~/lab/the-dom-types/nodes`. Write `make.ts` that creates an anchor with `const link = document.createElement("a")`. Set its `href` to `"https://example.com"` and its `textContent` to `"Home"`, and add the class `"nav"` with `classList.add`. `href` is available with no cast, because the element is an `HTMLAnchorElement`.

  One check runs `tsc --noEmit make.ts`, which must report no errors. Another looks for `link.href` in `make.ts`.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/nodes
hints:
  - 'Start from `const link = document.createElement("a")`.'
  - 'Set `link.href` and `link.textContent`, and call `link.classList.add("nav")`.'
  - 'No cast is needed. The element type already has `href`.'
checks:
  - name: The created anchor type-checks
    run: cd /home/learner/lab/the-dom-types/nodes && tsc --noEmit make.ts && echo clean
    expect: clean
  - name: It sets href on the anchor
    run: cd /home/learner/lab/the-dom-types/nodes && grep -q 'link.href' make.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/nodes
  cat > make.ts <<'EOF'
  const link = document.createElement("a")
  link.href = "https://example.com"
  link.textContent = "Home"
  link.classList.add("nav")
  EOF
  tsc --noEmit make.ts && echo clean
```

```task
id: cmn-wrong-prop
title: Let the type catch a wrong property
goal: |
  Work in `~/lab/the-dom-types/nodes`. Write `oops.ts` that creates a `<div>` with `document.createElement("div")` and tries to set `.href` on it. Compile it. The compiler rejects it with `TS2339`, which shows that the specific type of the element guards against a property from a different tag.

  One check runs `tsc --noEmit oops.ts` and looks for `TS2339` in the output.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/nodes
hints:
  - 'Create the div, then write `box.href = "..."`.'
  - 'The compile fails on purpose, so read the error.'
  - 'Search the output for `TS2339` with `grep`.'
checks:
  - name: href on a div is rejected
    run: cd /home/learner/lab/the-dom-types/nodes && tsc --noEmit oops.ts 2>&1 | grep -q 'TS2339' && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/nodes
  cat > oops.ts <<'EOF'
  const box = document.createElement("div")
  box.href = "https://example.com"
  EOF
  tsc --noEmit oops.ts 2>&1 | grep -q 'TS2339' && echo ok
```
