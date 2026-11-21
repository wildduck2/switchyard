---
id: element-types-and-casts
title: Element types and casts
summary: "A class or attribute selector gives you the general `Element`, which has no `value`, no `href` and none of the other properties specific to a kind of tag. To reach those, you tell the compiler the real type of the element. There are three ways, from least to most safe. They are a type assertion with `as`, the generic type parameter on `querySelector` and an `instanceof` guard that checks at runtime. The first two are promises that the compiler cannot verify, and the third is the one that cannot be wrong. This lesson shows all three and when each one is the right choice."
minutes: 25
objectives:
  - "Explain why `Element` lacks properties of specific tags, such as `value` and `href`"
  - "Reach a specific element type with an `as` assertion"
  - "Reach it with the generic type parameter on `querySelector`"
  - "Reach it safely with an `instanceof` guard"
  - "Choose `instanceof` when the kind of the element is not guaranteed"
sources:
  - title: "TypeScript Handbook: Type Assertions"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-assertions
  - title: "MDN: Element"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Element
  - title: "MDN: HTMLInputElement"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTMLInputElement
resources:
  - title: "TypeScript Handbook: instanceof Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#instanceof-narrowing
    kind: docs
    note: "The guard that both narrows the type and checks at runtime. DOM constructors such as `HTMLInputElement` are real values, so `instanceof` works with them."
  - title: "MDN: HTMLElement"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTMLElement
    kind: reference
    note: "The base of the specific HTML element types. `HTMLElement` extends `Element`, and the classes for specific tags, such as `HTMLInputElement`, extend `HTMLElement` and add the properties that this lesson uses."
---

## Element is the general case

When a query returns `Element | null`, the `Element` that you get is the common shape that every element shares, with members such as `id`, `classList`, `textContent` and `getAttribute`. It has nothing specific to a kind of tag. The `value` of an `<input>` and the `href` of an `<a>` live on the specific subclasses, and `Element` does not know that you have one. Use `value` on an element found by a class selector, and the compiler stops you:

```console runnable
$ mkdir -p ~/lab/the-dom-types/casts

$ cd ~/lab/the-dom-types/casts

$ cat > general.ts <<'EOF'
const field = document.querySelector(".field")
if (field) {
  field.value = "hi"
}
EOF

$ tsc --noEmit general.ts
general.ts(3,9): error TS2339: Property 'value' does not exist on type 'Element'.
```

The error points at `(3,9)`, the word `value` on line 3. `TS2339` is correct, because a `.field` could be a `<div>`, a `<span>` or any other tag, and most elements have no `value`. The compiler will not let you assume. You have to supply the fact that it lacks, which is that this element is an `<input>`. There are three ways to do that.

## Way one: the `as` assertion

A type assertion with `as` tells the compiler to treat the value as a type that you name. Nobody checks that promise, as [[type-guards-and-assertions]] explained, but it is the most direct tool:

```console runnable
$ cat > cast.ts <<'EOF'
const field = document.querySelector(".field") as HTMLInputElement | null
if (field) {
  field.value = "hi"
  console.log(field.value)
}
EOF

$ tsc --noEmit cast.ts

$ echo "exit $?"
exit 0
```

By asserting `as HTMLInputElement | null`, you keep the honest `| null`, because the element might still be missing, while you promise that if it exists, it is an input. Inside the guard, `value` is available. The danger is real. If `.field` is a `<div>`, this compiles anyway, and `field.value = "hi"` does nothing useful at runtime, with no error. The assertion moved the risk from compile time to runtime, which is fine when you control the markup and dangerous when you do not.

## Way two: the generic type parameter

`querySelector` takes an optional type parameter that does the same job more neatly and adds the `| null` for you:

```console runnable
$ cat > generic.ts <<'EOF'
const field = document.querySelector<HTMLInputElement>(".field")
if (field) {
  field.value = "hi"
}
EOF

$ tsc --noEmit generic.ts

$ echo "exit $?"
exit 0
```

`querySelector<HTMLInputElement>(".field")` returns `HTMLInputElement | null`. It is cleaner than the `as` form, and it reads as "find an input with this selector." But it is the same promise. Nothing checks the type parameter against the real markup, and nothing checks `as` either. If the selector matches something other than an input, the wrong type goes unnoticed. Use it when you know the kind of the element, and use the third way when you do not.

```quiz
id: etc-value-on-element
question: "`const el = document.querySelector(\".field\")` gives `Element | null`, and `el.value` is `TS2339: Property 'value' does not exist on type 'Element'`. Why?"
options:
  - text: "`value` belongs to `HTMLInputElement` and not the base `Element`, because a class selector could match any tag"
    correct: true
  - "`value` is misspelled, because the property is called `val`"
  - "`Element` is read-only, because query results cannot be changed"
  - "You must always call `.getAttribute(\"value\")`, because properties are not typed"
explain: "The base `Element` has only the properties that every element shares. Members of specific tags, such as `value`, live on subclasses such as `HTMLInputElement`. A class selector cannot tell the compiler which subclass you have, so you must supply that yourself."
```

## Way three: the `instanceof` guard, which checks

The two casts tell the compiler something that it cannot verify. An `instanceof` guard checks. The DOM element classes are real constructors at runtime, so `el instanceof HTMLInputElement` runs a real test and narrows the type on the true side:

```console runnable
$ cat > guard.ts <<'EOF'
const field = document.querySelector(".field")
if (field instanceof HTMLInputElement) {
  field.value = "checked and safe"
  console.log(field.value)
}
EOF

$ tsc --noEmit guard.ts

$ echo "exit $?"
exit 0
```

This is the safe version. Inside `if (field instanceof HTMLInputElement)`, two things are true at once. The compiler has narrowed `field` to `HTMLInputElement`, so `value` type-checks. The code has also confirmed it at runtime, so if `.field` is a `<div>`, the block is skipped instead of misbehaving. The `instanceof` guard handles the `null` too, because `null instanceof HTMLInputElement` is `false`, so a missing element fails the test. This is the same `instanceof` narrowing that [[narrowing]] covers, and for DOM code where you do not control the kind of the element, it is the right default.

```quiz
id: etc-instanceof-safe
question: "Why is `if (el instanceof HTMLInputElement)` safer than `el as HTMLInputElement`?"
options:
  - text: "`instanceof` narrows only when a real runtime check passes, because `as` is a promise that compiles even for a different kind of element"
    correct: true
  - "`instanceof` is safer because it runs faster"
  - "`as` is less safe because it does not work on DOM elements"
  - "Neither is safer, because they compile to the same code"
explain: "An assertion changes the compile-time type with no runtime check, so a wrong assertion fails quietly later. `instanceof` tests the real class of the element and narrows only inside the branch where it passes, and it also rules out `null`."
```

```mistakes
- **Casting when you are not sure.** `as HTMLInputElement` on an element that might be something else compiles and then misbehaves at runtime. If the kind is not guaranteed, use `instanceof`.
- **Thinking that the generic parameter is safer than `as`.** `el as HTMLInputElement` and `querySelector<HTMLInputElement>` are the same promise, and neither checks the markup. Only `instanceof` checks.
- **Dropping the `| null` when you assert.** `as HTMLInputElement` without `| null` also claims that the element exists. Keep `| null`, or use `instanceof`, which rejects `null` anyway.
- **Using `getAttribute("value")` to avoid the type.** That returns the attribute string, not the live `value` property, and the two differ once the user types. Get the real `HTMLInputElement` instead.
```

## Practice

```task
id: etc-instanceof
title: Reach the value of an input safely
goal: |
  Work in `~/lab/the-dom-types/casts`. Write `safe.ts` that queries `document.querySelector(".name")`, guards the result with `if (... instanceof HTMLInputElement)` and, inside the block, reads `field.value` into a `const`. The `instanceof` is what makes `value` available.

  One check runs `tsc --noEmit safe.ts`, which must report no errors. Another looks for `instanceof HTMLInputElement` in `safe.ts`.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/casts
hints:
  - 'Start from `const field = document.querySelector(".name")`.'
  - 'Guard with `if (field instanceof HTMLInputElement) { ... }`.'
  - 'Inside the block, `field.value` type-checks and `null` is ruled out.'
checks:
  - name: The guarded access type-checks
    run: cd /home/learner/lab/the-dom-types/casts && tsc --noEmit safe.ts && echo clean
    expect: clean
  - name: It uses an instanceof guard
    run: cd /home/learner/lab/the-dom-types/casts && grep -q 'instanceof HTMLInputElement' safe.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/casts
  cat > safe.ts <<'EOF'
  const field = document.querySelector(".name")
  if (field instanceof HTMLInputElement) {
    const entered = field.value
    console.log(entered)
  }
  EOF
  tsc --noEmit safe.ts && echo clean
```

```task
id: etc-generic
title: Use the generic query parameter
goal: |
  Work in `~/lab/the-dom-types/casts`. Write `link.ts` that selects an anchor with `document.querySelector<HTMLAnchorElement>(".home")`, guards against `null` and, inside the block, reads `el.href` into a `const`. The type parameter gives you the `href` of an anchor.

  One check runs `tsc --noEmit link.ts`, which must report no errors. Another looks for `querySelector<HTMLAnchorElement>` in `link.ts`.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/casts
hints:
  - 'Write `document.querySelector<HTMLAnchorElement>(".home")`.'
  - 'The result is `HTMLAnchorElement | null`, so guard with `if (el)`.'
  - '`href` is a property of `HTMLAnchorElement`.'
checks:
  - name: The generic query type-checks
    run: cd /home/learner/lab/the-dom-types/casts && tsc --noEmit link.ts && echo clean
    expect: clean
  - name: It uses the generic type parameter
    run: cd /home/learner/lab/the-dom-types/casts && grep -q 'querySelector<HTMLAnchorElement>' link.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/casts
  cat > link.ts <<'EOF'
  const el = document.querySelector<HTMLAnchorElement>(".home")
  if (el) {
    const target = el.href
    console.log(target)
  }
  EOF
  tsc --noEmit link.ts && echo clean
```
