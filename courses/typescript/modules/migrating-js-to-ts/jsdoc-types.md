---
id: jsdoc-types
title: "JSDoc types"
summary: "You do not have to rename a file to type it. The compiler reads type information from JSDoc comments, so a `.js` file can gain real, enforced types while staying byte-for-byte runnable JavaScript — no build step, no syntax the engine rejects. This lesson types a function's parameters with `@param`, a variable with `@type`, and an object shape with `@typedef`/`@property`, watches `checkJs` enforce every one of them at the call site, quiets the implicit-`any` flood from the previous lesson, and emits a real `.d.ts` from the JSDoc to prove the types are the genuine article and not a weaker dialect."
minutes: 25
objectives:
  - "Type function parameters and returns with `@param` and `@returns`"
  - "Annotate a variable with `@type` and have the compiler enforce it"
  - "Describe an object shape with `@typedef` and `@property`"
  - "Quiet the implicit-`any` flood by annotating untyped parameters in place"
  - "Emit a real `.d.ts` from JSDoc, confirming the types are first-class"
sources:
  - title: "TypeScript Handbook: JSDoc Reference"
    url: https://www.typescriptlang.org/docs/handbook/jsdoc-supported-types.html
  - title: "TypeScript Handbook: Type Checking JavaScript Files"
    url: https://www.typescriptlang.org/docs/handbook/type-checking-javascript-files.html
  - title: "TypeScript tsconfig: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
resources:
  - title: "TypeScript Handbook: Creating .d.ts Files from .js files"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/dts-from-js.html
    kind: docs
    note: "The workflow this lesson ends on — turning JSDoc-annotated JavaScript into shipped declaration files with `--declaration`, so a JS library can publish accurate types."
  - title: "JSDoc: @typedef"
    url: https://jsdoc.app/tags-typedef.html
    kind: reference
    note: "The JSDoc project's own definition of `@typedef`. TypeScript reads a useful subset of JSDoc; this is the origin of the tag syntax, including the `@property` lines that describe an object's members."
---

## Types without changing the code

A JSDoc comment is just a comment — `/** ... */` above a declaration. The JavaScript engine ignores it completely, so the file runs exactly as before. But the TypeScript compiler *reads* it, and the type tags inside become real types it enforces. That is the whole idea: you add types to JavaScript without writing any TypeScript syntax, so the file never stops being valid JavaScript and never needs a build step to run.

This matters in a migration because it decouples two things that feel joined: *typing* your code and *renaming* it to `.ts`. With JSDoc you can type a `.js` file fully, catch bugs, get editor autocomplete — all while the file stays plain JavaScript that Node runs directly. The rename, when it comes, is then a formality.

Start with the untyped function from the last lesson, the one `checkJs` could not help because it had no parameter types:

```console runnable
$ mkdir -p ~/lab/migrating-js-to-ts/jsdoc

$ cd ~/lab/migrating-js-to-ts/jsdoc

$ cat > area.js <<'EOF'
// @ts-check

/**
 * @param {number} width
 * @param {number} height
 * @returns {number}
 */
function area(width, height) {
  return width * height
}

console.log(area(3, "four"))
EOF
```

The `@param {number} width` lines give `width` and `height` real types, and `@returns {number}` types the result. Now the bug at the bottom — a string passed where a number belongs — is a type error the compiler can see:

```console
$ tsc --allowJs --noEmit area.js
area.js(12,21): error TS2345: Argument of type 'string' is not assignable to parameter of type 'number'.
```

`TS2345` at the call site, from a `.js` file. The JSDoc did two jobs at once: it silenced the implicit-`any` errors those untyped parameters used to raise, *and* it turned `area(3, "four")` into the caught mistake it always was. Notice `checkJs` is not even set — `// @ts-check` opted the file in, exactly as the previous lesson showed.

```quiz
id: jd-runnable
question: "Why can you type a `.js` file with JSDoc and still run it unchanged in Node?"
options:
  - text: "JSDoc types live in comments; the engine ignores comments, while the TypeScript compiler reads the type tags inside them"
    correct: true
  - "Node has a built-in JSDoc type checker that enforces them at runtime"
  - "The JSDoc is stripped by a required build step before running"
  - "JSDoc types only work in `.ts` files, not `.js`"
explain: "A JSDoc comment is a comment: the JavaScript engine skips it entirely, so the file runs as-is. TypeScript parses the type tags for checking. That separation is what lets you add enforced types to JavaScript with no build step."
```

## @type for variables, @typedef for shapes

`@param` and `@returns` cover functions. For a variable, the tag is `@type`, written on the line above it. And when you need a named object shape — the JSDoc equivalent of an `interface` — you build it with `@typedef` and one `@property` line per member:

```console runnable
$ cat > shapes.js <<'EOF'
// @ts-check

/**
 * @typedef {object} User
 * @property {string} name
 * @property {number} age
 */

/** @type {User} */
const ada = { name: "Ada", age: "36" }

/** @param {User} u */
function label(u) {
  return u.name + " is " + u.age
}

console.log(label({ name: "Grace" }))
EOF
```

Two deliberate mistakes here, and the compiler catches both:

```console
$ tsc --allowJs --noEmit shapes.js
shapes.js(10,28): error TS2322: Type 'string' is not assignable to type 'number'.
shapes.js(17,19): error TS2741: Property 'age' is missing in type '{ name: string; }' but required in type 'User'.
```

`TS2322` flags `age: "36"` — a string where the `User` typedef said `number`. `TS2741` flags the call `label({ name: "Grace" })` — an object missing the required `age` property. The `@typedef` created a reusable named type, and both the `@type` annotation and the `@param` referenced it by name, just as two `.ts` declarations would share an `interface`. This is a complete object shape, enforced everywhere it is used, defined entirely in comments.

## Quieting the flood

Recall the implicit-`any` avalanche from the previous lesson — the untyped shopping cart that raised four errors the moment `checkJs` looked at it. JSDoc is the surgical fix: annotate the parameters and the growing array, and the noise disappears while the real checking stays on.

```console runnable
$ cat > cart.js <<'EOF'
// @ts-check

/**
 * @typedef {object} Item
 * @property {string} name
 * @property {number} price
 */

/** @type {Item[]} */
const items = []

/**
 * @param {string} name
 * @param {number} price
 */
function addItem(name, price) {
  items.push({ name, price })
}

addItem("book", 12)

const total = items.reduce((sum, item) => sum + item.price, 0)

console.log(total.toFixed(2))
EOF

$ tsc --allowJs --checkJs --noEmit cart.js

$ echo "exit $?"
exit 0
```

Silent. The `@type {Item[]}` gave the array a real element type, so `item.price` inside `reduce` is a `number` and `total` is a `number` — no implicit `any` anywhere. And it runs as the JavaScript it always was:

```console runnable
$ tsx cart.js
12.00
```

This is the migration move in miniature: for every implicit-`any` error `checkJs` reports, you add the JSDoc that answers it, and the file ends up typed without ever leaving JavaScript.

```quiz
id: jd-typedef
question: "Which JSDoc builds a reusable named object type with a required `string` `name` and a `number` `age`?"
options:
  - text: "`@typedef {object} User` followed by `@property {string} name` and `@property {number} age`"
    correct: true
  - "`@type {User}` with the fields listed inline"
  - "`@interface User` with `@field` lines"
  - "`@param {object} User` naming each property"
explain: "`@typedef {object} Name` declares the type and each `@property {T} field` adds a member, the JSDoc analogue of an `interface`. `@type` *uses* a type on a variable; `@param` types a function parameter; neither declares a reusable named shape."
```

## Proof the types are real: emit a .d.ts

It is fair to wonder whether JSDoc types are a weaker, second-class dialect. They are not — they are the same type system, parsed from a different place. The proof is that the compiler can generate a declaration file from JSDoc-annotated JavaScript, and the output is an ordinary `.d.ts`:

```console runnable
$ cat > name.js <<'EOF'
/**
 * @param {string} first
 * @param {string} last
 * @returns {string}
 */
export function fullName(first, last) {
  return first + " " + last
}
EOF

$ tsc --allowJs --declaration --emitDeclarationOnly name.js

$ cat name.d.ts
/**
 * @param {string} first
 * @param {string} last
 * @returns {string}
 */
export declare function fullName(first: string, last: string): string;
```

The emitted `name.d.ts` has a fully typed signature — `fullName(first: string, last: string): string` — generated from nothing but the JSDoc. This is exactly how a JavaScript library ships accurate types to its TypeScript consumers without being rewritten: annotate with JSDoc, emit with `--declaration`, publish the `.d.ts`. The declaration-files story is the subject of [[declaration-files]]; here the point is narrower and settled — a type written in a comment is a real TypeScript type.

```mistakes
- **Thinking JSDoc types are weaker than annotations.** They compile to the same types and emit the same `.d.ts`. Prefer `.ts` syntax when a file is already `.ts`, but in a `.js` file JSDoc is the full type system, not a lesser one.
- **Writing `@param name {number}` instead of `@param {number} name`.** The type goes in braces *first*, then the parameter name. The reversed order is silently ignored and the parameter stays `any`.
- **Expecting the comment to do anything at runtime.** JSDoc is erased-by-default — it is already just a comment. It changes what the compiler knows, never what the program does; a wrong `@type` is a compile error, not a runtime guard.
- **Forgetting `@typedef` members are `@property`, not `@param`.** `@param` is for function parameters. An object shape's fields are `@property` lines under the `@typedef`.
```

## Practice

```task
id: jd-param-types
title: Type a function with @param
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-jsdoc`. Write two plain-JavaScript files, each with `// @ts-check` and a function `perimeter(width, height)` returning `2 * (width + height)`, both parameters and the return typed `number` in JSDoc. In `bad.js` the call is `perimeter(4, "five")`; in `rect.js` it is `perimeter(4, 5)`. Confirm `bad.js` is caught as `TS2345` and `rect.js` type-checks and runs.

  Running `tsx rect.js` must print:

  ```
  18
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-jsdoc
hints:
  - 'The type goes in braces before the name: `@param {number} width`.'
  - 'The first line of each file must be `// @ts-check`.'
  - 'Run with `tsx rect.js`.'
checks:
  - name: A wrong-typed argument is caught
    run: cd /home/learner/lab/migrating-js-to-ts/practice-jsdoc && tsc --allowJs --noEmit bad.js 2>&1 | grep -q TS2345 && echo caught
    expect: caught
  - name: The correct version type-checks
    run: cd /home/learner/lab/migrating-js-to-ts/practice-jsdoc && tsc --allowJs --noEmit rect.js && echo clean
    expect: clean
  - name: The correct version runs
    run: cd /home/learner/lab/migrating-js-to-ts/practice-jsdoc && tsx rect.js
    expect: '18'
solution: |
  cd ~/lab/migrating-js-to-ts/practice-jsdoc
  cat > bad.js <<'EOF'
  // @ts-check

  /**
   * @param {number} width
   * @param {number} height
   * @returns {number}
   */
  function perimeter(width, height) {
    return 2 * (width + height)
  }

  console.log(perimeter(4, "five"))
  EOF
  cat > rect.js <<'EOF'
  // @ts-check

  /**
   * @param {number} width
   * @param {number} height
   * @returns {number}
   */
  function perimeter(width, height) {
    return 2 * (width + height)
  }

  console.log(perimeter(4, 5))
  EOF
  tsc --allowJs --noEmit rect.js
  tsx rect.js
```

```task
id: jd-typedef-shape
title: Describe an object with @typedef
goal: |
  Still in `~/lab/migrating-js-to-ts/practice-jsdoc`, write two files, each with `// @ts-check`, a `@typedef {object} Point` with `@property {number} x` and `@property {number} y`, and a function `/** @param {Point} p */ function show(p) { return p.x + "," + p.y }`. In `point.js` the call is `show({ x: 1 })` — missing `y`; in `good.js` it is `show({ x: 1, y: 2 })`. Confirm `point.js` is caught as `TS2741` and `good.js` type-checks and runs.

  Running `tsx good.js` must print:

  ```
  1,2
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-jsdoc
hints:
  - 'Members of a `@typedef` are `@property {type} name` lines, one per field.'
  - 'Reference the typedef by name: `@param {Point} p`.'
  - 'Redirect stderr with `2>&1` before the grep.'
checks:
  - name: A missing property is caught against the typedef
    run: cd /home/learner/lab/migrating-js-to-ts/practice-jsdoc && tsc --allowJs --noEmit point.js 2>&1 | grep -q TS2741 && echo caught
    expect: caught
  - name: A complete point type-checks
    run: cd /home/learner/lab/migrating-js-to-ts/practice-jsdoc && tsc --allowJs --noEmit good.js && echo clean
    expect: clean
  - name: The complete point runs
    run: cd /home/learner/lab/migrating-js-to-ts/practice-jsdoc && tsx good.js
    expect: '1,2'
solution: |
  cd ~/lab/migrating-js-to-ts/practice-jsdoc
  cat > point.js <<'EOF'
  // @ts-check

  /**
   * @typedef {object} Point
   * @property {number} x
   * @property {number} y
   */

  /** @param {Point} p */
  function show(p) {
    return p.x + "," + p.y
  }

  console.log(show({ x: 1 }))
  EOF
  cat > good.js <<'EOF'
  // @ts-check

  /**
   * @typedef {object} Point
   * @property {number} x
   * @property {number} y
   */

  /** @param {Point} p */
  function show(p) {
    return p.x + "," + p.y
  }

  console.log(show({ x: 1, y: 2 }))
  EOF
  tsc --allowJs --noEmit good.js
  tsx good.js
```
