---
id: template-literal-type-syntax
title: "The syntax"
summary: "A template literal type looks exactly like a template literal string, but it lives in type position: `` `Hello, ${string}` `` is the type of every string that starts with `Hello, `. Drop a union into one of the `${}` slots and the type becomes the full cross product of every combination — two unions of two members each give a four-member union of literal strings. This lesson writes template literal types with plain, `string`, `number` and union placeholders, reads the cross product the compiler builds, and shows the error you get when a value does not fit the pattern."
minutes: 24
objectives:
  - "Write a template literal type with a literal, `string` and `number` placeholder"
  - "Interpolate a union and read the cross product the compiler produces"
  - "Reveal a computed string type by forcing an assignability error"
  - "Explain that a `${string}` placeholder is a pattern, not an enumerated union"
  - "Recognize the `TS2322` error when a value does not match the pattern"
sources:
  - title: "TypeScript Handbook: Template Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/template-literal-types.html
  - title: "MDN: Template literals"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Template_literals
resources:
  - title: "TypeScript 4.1 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-4-1.html
    kind: reference
    note: "Where template literal types were introduced, with the cross-product rule stated plainly: when a placeholder is a union, the result is the union of every combination. The reference for the second half of this lesson."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The chapter on literal types and unions — the building blocks a template literal type is assembled from. Read it first if `\"a\" | \"b\"` as a type is still new."
---

## A string shape as a type

You already know a literal type: `"hello"` is a type only the string `"hello"` satisfies. A **template literal type** generalizes that. It is written with backticks and `${}` placeholders, exactly like a runtime template string, but it appears where a type goes — and it describes a *shape* that a string must match.

Start with the simplest useful one: a placeholder of `string`, which stands for "any string at all in this slot."

```console runnable
$ mkdir -p ~/lab/template-literal-types

$ cd ~/lab/template-literal-types

$ cat > greeting.ts <<'EOF'
type Greeting = `Hello, ${string}`
const a: Greeting = "Hello, Ada"
const b: Greeting = "Goodbye"
EOF

$ tsc --noEmit greeting.ts
greeting.ts(3,7): error TS2322: Type '"Goodbye"' is not assignable to type '`Hello, ${string}`'.
```

`Greeting` is the type of every string beginning with `Hello, `. `"Hello, Ada"` matches, so line 2 is silent. `"Goodbye"` does not, so line 3 is `TS2322`, and the error message prints the type back verbatim: `` `Hello, ${string}` ``. The placeholder `${string}` is a *pattern*, not a list — there are infinitely many strings that start with `Hello, `, and the compiler checks the shape rather than enumerating them.

A `${number}` placeholder works the same way, but only accepts the part of the string that looks like a number:

```console runnable
$ cat > port.ts <<'EOF'
type Port = `localhost:${number}`
const p: Port = "localhost:8080"
const q: Port = "localhost:abc"
EOF

$ tsc --noEmit port.ts
port.ts(3,7): error TS2322: Type '"localhost:abc"' is not assignable to type '`localhost:${number}`'.
```

`"localhost:8080"` matches `` `localhost:${number}` ``; `"localhost:abc"` does not, because `abc` is not a number, so it fails with `TS2322`. The placeholder constrains what can fill the slot.

```quiz
id: tlt-pattern
question: "What does the type `` `Hello, ${string}` `` describe?"
options:
  - text: "Every string that starts with `Hello, `, followed by any characters"
    correct: true
  - "Only the exact string `Hello, ${string}` with the dollar-brace included"
  - "A list of every possible greeting, enumerated at compile time"
  - "Any string containing the word `Hello` anywhere"
explain: "A `${string}` placeholder is a pattern: it matches any string in that position. So the type is every string beginning with the literal prefix `Hello, `. It is checked structurally, not expanded into a finite list."
```

## A union placeholder builds a cross product

The placeholders above are open-ended. The real power appears when a placeholder is a **union of literals**. Then the template literal type is the union of every string you can build by choosing one member from each placeholder — the full cross product.

Two placeholders, each a two-member union, give four results. Read them back by assigning a value that fits none of them, so the error lists the whole union:

```console runnable
$ cat > swatch.ts <<'EOF'
type Shade = "light" | "dark"
type Color = "red" | "blue"
type Swatch = `${Shade}-${Color}`
const s: Swatch = "x"
EOF

$ tsc --noEmit swatch.ts
swatch.ts(4,7): error TS2322: Type '"x"' is not assignable to type '"dark-blue" | "dark-red" | "light-blue" | "light-red"'.
```

`Swatch` expanded to `"dark-blue" | "dark-red" | "light-blue" | "light-red"` — every pairing of a `Shade` with a `Color`, joined by the literal `-`. Two choices times two choices is four strings, and the compiler built all of them. You never wrote those four strings; you wrote the two small unions and the shape, and the cross product fell out.

This is the technique you will use all through this part: a computed type cannot be printed at runtime, so you **reveal** it by assigning a value the type rejects (`"x"` here) and reading the type out of the `TS2322` message. Keep it in your pocket — every lesson that follows leans on it.

## Why the reveal, and not a declaration file

You might reach for `tsc --declaration` to read a type, as earlier modules did. For a named template literal alias that does not help: the compiler keeps the alias in its template form rather than expanding it.

```console runnable
$ cat > emit.ts <<'EOF'
type Shade = "light" | "dark"
type Color = "red" | "blue"
type Swatch = `${Shade}-${Color}`
EOF

$ tsc --declaration --emitDeclarationOnly emit.ts

$ cat emit.d.ts
type Shade = "light" | "dark";
type Color = "red" | "blue";
type Swatch = `${Shade}-${Color}`;
```

The declaration shows `` `${Shade}-${Color}` ``, not the four-member union — the alias is printed as written. The compiler only expands the cross product when it has to compare a value against it, which is exactly what the assignability reveal forces. So for template literal types, prefer the reveal.

```quiz
id: tlt-cross
question: "How many members does `` `${A}-${B}` `` have when `A` is `\"x\" | \"y\" | \"z\"` and `B` is `\"1\" | \"2\"`?"
options:
  - text: "Six — every combination of one `A` with one `B`"
    correct: true
  - "Five — the members of `A` plus the members of `B`"
  - "Two — only the `B` choices matter"
  - "Infinite — a template literal type is always open-ended"
explain: "A union placeholder produces the cross product: three choices for `A` times two for `B` is six literal strings. Only a `${string}` or `${number}` placeholder is open-ended; a union placeholder is finite and fully enumerated."
```

```mistakes
- **Reading a template literal alias from a `.d.ts`.** The compiler keeps the alias in template form there. Force the cross product to appear by assigning a non-matching value and reading the `TS2322` error.
- **Expecting `${string}` to be a finite union.** It is a pattern that matches any string in that slot, not an enumerated list. Only a union placeholder produces a finite set of literals.
- **Forgetting the literal text between placeholders is required to match.** `` `${Shade}-${Color}` `` needs the `-`. A string like `"lightred"` with no dash does not match.
- **Writing a template literal type with a value placeholder.** `` `port-${8080}` `` is fine (a literal), but you cannot interpolate a runtime variable into a type. Placeholders are types: `string`, `number`, a literal, or a union of them.
```

## Practice

```task
id: tlt-build-event
title: Build an event-name type
goal: |
  Work in `~/lab/template-literal-types`. Write `event.ts` with two unions — `type Entity = "user" | "order"` and `type Action = "created" | "shipped"` — and a template literal type `type DomainEvent = ` `` `${Entity}.${Action}` `` ``, joined with a dot. (Name it `DomainEvent`, not `Event`: `Event` is a built-in DOM type and would collide.)

  Add a line `const probe: DomainEvent = "nope"` that assigns a non-matching string, so the compiler reveals the full cross product. Run `tsc --noEmit event.ts` and confirm the error lists all four event names.
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'The placeholder slots hold the two union types, joined by a literal `.`.'
  - 'Assign a wrong value like `"nope"` to force the union to print in the error.'
  - 'The four names are the cross product: entity, a dot, then action. Avoid the name `Event` — it is a DOM global.'
checks:
  - name: The cross product contains every entity-action pair
    run: cd /home/learner/lab/template-literal-types && tsc --noEmit event.ts 2>&1 | grep -q 'user.created' && tsc --noEmit event.ts 2>&1 | grep -q 'order.shipped' && echo ok
    expect: ok
solution: |
  cd ~/lab/template-literal-types
  cat > event.ts <<'EOF'
  type Entity = "user" | "order"
  type Action = "created" | "shipped"
  type DomainEvent = `${Entity}.${Action}`
  const probe: DomainEvent = "nope"
  EOF
  tsc --noEmit event.ts
```

```task
id: tlt-prefix-pattern
title: Constrain a string with a prefix pattern
goal: |
  Still in `~/lab/template-literal-types`, write `route.ts` with `type Route = ` `` `/${string}` `` `` — the type of any path that starts with a slash. Assign one value that matches (`"/users"`) and one that does not (`"users"` with no leading slash).

  Run `tsc --noEmit route.ts` and confirm it reports exactly one error, on the value with no leading slash.
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'The pattern is a literal `/` followed by a `${string}` placeholder.'
  - 'A string with no leading slash does not match and raises `TS2322`.'
  - 'A `${string}` placeholder accepts any characters after the slash.'
checks:
  - name: Only the slash-less value is rejected
    run: cd /home/learner/lab/template-literal-types && tsc --noEmit route.ts 2>&1 | grep -c 'error TS2322'
    expect: '1'
solution: |
  cd ~/lab/template-literal-types
  cat > route.ts <<'EOF'
  type Route = `/${string}`
  const ok: Route = "/users"
  const bad: Route = "users"
  EOF
  tsc --noEmit route.ts
```
