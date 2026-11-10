---
id: element-types-and-casts
title: Element types and casts
summary: "A class or attribute selector gives you the general `Element`, which has no `value`, no `href`, none of the properties specific to a kind of tag. To reach those you tell the compiler the element's real type — and there are three ways, in rising order of safety: a type assertion with `as`, the generic type parameter on `querySelector`, and an `instanceof` guard that actually checks at runtime. The first two are promises the compiler cannot verify; the third is the one that cannot lie. This lesson shows all three and when each is the right call."
minutes: 25
objectives:
  - "Explain why `Element` lacks tag-specific properties like `value` and `href`"
  - "Reach a specific element type with an `as` assertion"
  - "Reach it with the generic type parameter on `querySelector`"
  - "Reach it safely with an `instanceof` guard"
  - "Choose `instanceof` when the element's kind is not guaranteed"
sources:
  - title: "TypeScript Handbook: Type assertions"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#type-assertions
  - title: "MDN: Element"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Element
  - title: "MDN: HTMLInputElement"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTMLInputElement
resources:
  - title: "TypeScript Handbook: instanceof narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#instanceof-narrowing
    kind: docs
    note: "The guard that both narrows the type and checks at runtime. For DOM elements, the constructors like HTMLInputElement are real values, so instanceof works against them."
  - title: "MDN: HTMLElement"
    url: https://developer.mozilla.org/en-US/docs/Web/API/HTMLElement
    kind: reference
    note: "The base of the specific element types. Element sits below HTMLElement; the tag-specific classes like HTMLInputElement add the properties this lesson reaches for."
---

## Element is the general case

When a query returns `Element | null`, the `Element` you get is the lowest common shape every element shares — `id`, `classList`, `textContent`, `getAttribute`. What it does *not* have is anything specific to a kind of tag. An `<input>`'s `value`, an `<a>`'s `href`: those live on the specific subclasses, and `Element` does not know you have one. Reach for `value` on a class-selected element and the compiler stops you:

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
general.ts(3,5): error TS2339: Property 'value' does not exist on type 'Element'.
```

`TS2339` is correct: a `.field` could be a `<div>`, a `<span>`, anything, and most elements have no `value`. The compiler will not let you assume. You have to supply the information it lacks — that this particular element is an `<input>`. There are three ways to do that.

## Way one: the `as` assertion

A type assertion with `as` tells the compiler to treat the value as a type you name. It is a promise, checked by nobody — the subject of [[type-guards-and-assertions]] — but it is the most direct tool:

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

By asserting `as HTMLInputElement | null`, you keep the honest `| null` (the element might still be missing) while promising that *if* it exists, it is an input. Inside the guard, `value` is available. The danger is real: if `.field` is actually a `<div>`, this compiles anyway and `field.value = "hi"` silently does nothing useful at runtime. The assertion moved the risk from compile time to runtime — fine when you control the markup, dangerous when you do not.

## Way two: the generic type parameter

`querySelector` takes an optional type parameter that does the same job more neatly, with the `| null` added for you:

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

`querySelector<HTMLInputElement>(".field")` returns `HTMLInputElement | null` — cleaner than the `as` form, and it reads as "find me an input with this selector." But make no mistake: it is the same promise. The type parameter is not checked against the real markup any more than `as` is. If the selector matches a non-input, the lie is just as silent. Use it when you *know* the element's kind; reach for the third way when you do not.

```quiz
id: etc-value-on-element
question: "`const el = document.querySelector(\".field\")` gives `Element | null`, and `el.value` is `TS2339: Property 'value' does not exist on type 'Element'`. Why?"
options:
  - text: "`value` belongs to `HTMLInputElement`, not the base `Element`; a class selector could match any tag, so the compiler only knows you have an `Element`"
    correct: true
  - "`value` is spelled wrong"
  - "`Element` is read-only"
  - "You must call `.getAttribute(\"value\")` instead, always"
explain: "The base `Element` has only the properties every element shares. Tag-specific members like `value` live on subclasses such as `HTMLInputElement`. A class selector cannot tell the compiler which subclass you have, so you must supply that yourself."
```

## Way three: the `instanceof` guard, which cannot lie

The two casts tell the compiler something it cannot verify. An `instanceof` guard, by contrast, *checks* — the DOM element classes are real constructors at runtime, so `el instanceof HTMLInputElement` runs an actual test and narrows the type on the true side:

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

This is the safe version. Inside `if (field instanceof HTMLInputElement)`, two things are true at once: the compiler has narrowed `field` to `HTMLInputElement` (so `value` type-checks), and the code has genuinely confirmed it at runtime (so if `.field` is a `<div>`, the block is simply skipped instead of misbehaving). The `instanceof` guard also handles the `null` for free — `null instanceof HTMLInputElement` is `false`, so a missing element fails the test too. This is the same `instanceof` narrowing from [[narrowing]], and for DOM code where the element's kind is not under your control, it is the right default.

```quiz
id: etc-instanceof-safe
question: "Why is `if (el instanceof HTMLInputElement)` safer than `el as HTMLInputElement`?"
options:
  - text: "`instanceof` runs a real runtime check and narrows only when it passes; `as` is an unchecked promise that compiles even when the element is a different kind"
    correct: true
  - "`instanceof` is faster at runtime"
  - "`as` does not work on DOM elements at all"
  - "They are identical; `instanceof` is just longer to type"
explain: "An assertion changes the compile-time type with no runtime check, so a wrong assertion fails silently later. `instanceof` tests the element's real class and narrows only inside the passing branch, and it rules out `null` as a bonus."
```

```mistakes
- **Casting when you are not sure.** `as HTMLInputElement` on an element that might be something else compiles and then misbehaves at runtime. If the kind is not guaranteed, use `instanceof`.
- **Forgetting the cast keeps no runtime safety.** `el as HTMLInputElement` and `querySelector<HTMLInputElement>` are the same promise; neither checks the markup. Only `instanceof` checks.
- **Dropping the `| null` when you assert.** `as HTMLInputElement` (without `| null`) also claims the element exists. Keep `| null`, or use `instanceof`, which rejects `null` anyway.
- **Using `getAttribute(\"value\")` to dodge the type.** That returns the *attribute* string, not the live `value` property, and they differ once the user types. Reach the real `HTMLInputElement` instead.
```

## Practice

```task
id: etc-instanceof
title: Reach an input's value safely
goal: |
  Work in `~/lab/the-dom-types/casts`. Write `safe.ts` that queries `document.querySelector(".name")`, guards it with `if (... instanceof HTMLInputElement)`, and inside the block reads `field.value` into a `const`. Confirm it type-checks under `tsc --noEmit` — the `instanceof` is what makes `value` available.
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
  Still in `~/lab/the-dom-types/casts`, write `link.ts` that selects an anchor with `document.querySelector<HTMLAnchorElement>(".home")`, guards the `null`, and inside the block reads `el.href` into a `const`. Confirm it type-checks — the type parameter gives you the anchor-specific `href`.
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
