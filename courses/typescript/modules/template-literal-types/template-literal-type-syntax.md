---
id: template-literal-type-syntax
title: "The syntax"
summary: "A template literal type looks like a template literal string, but it appears where a type goes: `` `Hello, ${string}` `` is the type of every string that starts with `Hello, `. Put a union in one of the `${}` slots and the type becomes the cross product of every combination, so two unions of two members each give a union of four literal strings. This lesson writes template literal types with `string`, `number` and union placeholders, reads the cross product that the compiler builds and shows the error you get when a value does not fit the pattern."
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
    note: "The release that introduced template literal types. It states the cross product rule: when a placeholder is a union, the result is the union of every combination. The second half of this lesson relies on that rule."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The chapter on literal types and unions, the parts that a template literal type is built from. Read it first if a type such as `\"a\" | \"b\"` is still new to you."
---

## A string shape as a type

You already know literal types: `"hello"` is a type that only the string `"hello"` satisfies. A *template literal type* generalizes that. It is written with backticks and `${}` placeholders, like a runtime template string, but it appears where a type goes, and it describes a shape that a string must match.

Start with the simplest useful one, a `string` placeholder, which stands for any string in that slot:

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

`Greeting` is the type of every string that begins with `Hello, `. `"Hello, Ada"` matches, so line 2 has no error. `"Goodbye"` does not match, so line 3 fails with `TS2322`, and the error message prints the type as written: `` `Hello, ${string}` ``. The placeholder `${string}` is a pattern, not a list. Infinitely many strings start with `Hello, `, and the compiler checks the shape instead of listing them.

A `${number}` placeholder works the same way, but it accepts only text that reads as a number in that slot:

```console runnable
$ cat > port.ts <<'EOF'
type Port = `localhost:${number}`
const p: Port = "localhost:8080"
const q: Port = "localhost:abc"
EOF

$ tsc --noEmit port.ts
port.ts(3,7): error TS2322: Type '"localhost:abc"' is not assignable to type '`localhost:${number}`'.
```

`"localhost:8080"` matches `` `localhost:${number}` ``. `"localhost:abc"` does not, because `abc` is not a number, so it fails with `TS2322`. The placeholder limits what can fill the slot.

```quiz
id: tlt-pattern
question: "What does the type `` `Hello, ${string}` `` describe?"
options:
  - text: "Every string that starts with `Hello, `, followed by any characters"
    correct: true
  - "Only the exact string `Hello, ${string}` with the dollar-brace included"
  - "A list of every possible greeting, enumerated at compile time"
  - "Any string containing the word `Hello` anywhere"
explain: "A `${string}` placeholder is a pattern that matches any string in that position, so the type is every string that begins with the literal prefix `Hello, `. The compiler checks the shape and does not expand it into a finite list."
```

## A union placeholder builds a cross product

The placeholders above are open-ended. A placeholder can also be a union of literals. Then the template literal type is the union of every string you can build by choosing one member for each placeholder, which is the full cross product.

Two placeholders, each a union of two members, give four results. Read them back by assigning a value that fits none of them, so that the error lists the whole union:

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

`Swatch` expanded to `"dark-blue" | "dark-red" | "light-blue" | "light-red"`, every pairing of a `Shade` with a `Color`, joined by the literal `-`. Two choices times two choices make four strings, and the compiler built all of them. You did not write those four strings. You wrote the two small unions and the shape, and the compiler produced the cross product.

This is the same reveal that the rest of this part uses. A computed type cannot be printed at runtime, so you assign a value that the type rejects, `"x"` here, and read the type from the `TS2322` message. Every lesson in this module relies on it.

## Why the reveal and not a declaration file

You might use `tsc --declaration` to read a type, as earlier modules did. For a named template literal alias that does not help, because the declaration file keeps the alias in its template form:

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

The declaration file shows `` `${Shade}-${Color}` ``, not the four-member union, because a type alias is emitted as you wrote it. An error message, in contrast, prints the type that the compiler computed. So for template literal types, use the reveal.

```quiz
id: tlt-cross
question: "How many members does `` `${A}-${B}` `` have when `A` is `\"x\" | \"y\" | \"z\"` and `B` is `\"1\" | \"2\"`?"
options:
  - text: "Six, one for every combination of one `A` with one `B`"
    correct: true
  - "Five, the members of `A` plus the members of `B`"
  - "Two, because only the `B` choices matter"
  - "Infinitely many, because a template literal type is always open-ended"
explain: "A union placeholder produces the cross product: three choices for `A` times two for `B` make six literal strings. Only a placeholder such as `${string}` or `${number}` is open-ended, and a union placeholder gives a finite list."
```

```mistakes
- **Reading a template literal alias from a `.d.ts`.** A declaration file keeps the alias in template form. Make the cross product appear by assigning a value that does not match and reading the `TS2322` error.
- **Expecting `${string}` to be a finite union.** It is a pattern that matches any string in that slot, not an enumerated list. Only a union placeholder produces a finite set of literals.
- **Forgetting that the literal text between placeholders must match.** `` `${Shade}-${Color}` `` needs the `-`. A string such as `"lightred"` with no dash does not match.
- **Writing a template literal type with a value placeholder.** `` `port-${8080}` `` is fine, because `8080` there is a literal type, but you cannot interpolate a runtime variable into a type. Placeholders are types, such as `string`, `number`, a literal or a union of them.
```

## Practice

```task
id: tlt-build-event
title: Build an event-name type
goal: |
  Work in `~/lab/template-literal-types`. Write `event.ts` with two unions, `type Entity = "user" | "order"` and `type Action = "created" | "shipped"`, and a template literal type `` type DomainEvent = `${Entity}.${Action}` `` that joins them with a dot. Name it `DomainEvent`, not `Event`, because `Event` is a built-in DOM type and the names would clash.

  Add a line `const probe: DomainEvent = "nope"` that assigns a string that does not match, so the compiler reveals the full cross product. Run `tsc --noEmit event.ts` and confirm that the error lists all four event names:

  ```
  event.ts(4,7): error TS2322: Type '"nope"' is not assignable to type '"order.created" | "order.shipped" | "user.created" | "user.shipped"'.
  ```
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'The placeholder slots hold the two union types, joined by a literal `.`.'
  - 'Assign a wrong value such as `"nope"` to force the union to print in the error.'
  - 'The four names are the cross product: an entity, a dot and an action. Avoid the name `Event`, which is a DOM global.'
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
  Still in `~/lab/template-literal-types`, write `route.ts` with `` type Route = `/${string}` ``, the type of any path that starts with a slash. Assign one value that matches, `"/users"`, and one that does not, `"users"`, which has no leading slash.

  Run `tsc --noEmit route.ts` and confirm that it reports exactly one error, on the value with no leading slash:

  ```
  route.ts(3,7): error TS2322: Type '"users"' is not assignable to type '`/${string}`'.
  ```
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
