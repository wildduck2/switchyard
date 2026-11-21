---
id: jsdoc-types
title: "JSDoc types"
summary: "You do not have to rename a file to type it. The compiler reads type information from JSDoc comments, so a `.js` file can get real, enforced types and stay runnable JavaScript, with no build step and no syntax that the engine rejects. This lesson types the parameters of a function with `@param`, a variable with `@type` and an object shape with `@typedef` and `@property`. It watches the checker enforce each of them, quiets the flood of implicit `any` errors from the previous lesson and emits a real `.d.ts` from the JSDoc to show that these are full types and not a weaker form."
minutes: 25
objectives:
  - "Type function parameters and returns with `@param` and `@returns`"
  - "Annotate a variable with `@type` and have the compiler enforce it"
  - "Describe an object shape with `@typedef` and `@property`"
  - "Quiet the flood of implicit `any` errors by annotating untyped parameters in place"
  - "Emit a real `.d.ts` from JSDoc to confirm that the types are full types"
sources:
  - title: "TypeScript Handbook: JSDoc Reference"
    url: https://www.typescriptlang.org/docs/handbook/jsdoc-supported-types.html
  - title: "TypeScript Handbook: Type Checking JavaScript Files"
    url: https://www.typescriptlang.org/docs/handbook/type-checking-javascript-files.html
  - title: "TSConfig Reference: declaration"
    url: https://www.typescriptlang.org/tsconfig/#declaration
resources:
  - title: "TypeScript Handbook: Creating .d.ts Files from .js Files"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/dts-from-js.html
    kind: docs
    note: "The workflow that this lesson ends on. It turns JavaScript with JSDoc into declaration files with `--declaration`, so that a JavaScript library can publish accurate types."
  - title: "JSDoc: @typedef"
    url: https://jsdoc.app/tags-typedef.html
    kind: reference
    note: "The definition of `@typedef` from the JSDoc project. TypeScript reads a useful subset of JSDoc, and this page is the origin of the tag syntax, including the `@property` lines that describe the members of an object."
---

## Types without changing the code

A JSDoc comment is an ordinary comment, `/** ... */`, above a declaration. The JavaScript engine ignores it, so the file runs as before. But the TypeScript compiler reads it, and the type tags inside become real types that it enforces. You add types to JavaScript without writing any TypeScript syntax, so the file stays valid JavaScript and never needs a build step to run.

This matters in a migration because it separates two jobs that seem joined, typing your code and renaming it to `.ts`. With JSDoc, you can type a `.js` file fully, catch bugs and get completion in your editor, while the file stays plain JavaScript that Node runs directly. The rename, when it comes, is then a formality.

Start with the untyped `area` function from the last lesson, which had no parameter types, and add JSDoc to it:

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

The `@param {number}` lines give `width` and `height` real types, and `@returns {number}` types the result. Now the bug at the bottom, a string passed where a number belongs, is a type error that the compiler can see:

```console
$ tsc --allowJs --noEmit area.js
area.js(12,21): error TS2345: Argument of type 'string' is not assignable to parameter of type 'number'.
```

`TS2345` points at `(12,21)`, the `"four"` in the call, in a `.js` file. The JSDoc did two jobs at once. It removed the implicit `any` errors that the untyped parameters would raise, and it turned `area(3, "four")` into the caught mistake that it always was. Notice that `checkJs` is not even set, because `// @ts-check` opted the file in, as the previous lesson showed.

```quiz
id: jd-runnable
question: "Why can you type a `.js` file with JSDoc and still run it unchanged in Node?"
options:
  - text: "JSDoc types live in comments, because the engine ignores comments while the TypeScript compiler reads the type tags inside them"
    correct: true
  - "Node enforces them at runtime, because it has a built-in JSDoc type checker"
  - "A build step strips the JSDoc first, because Node cannot run files with JSDoc"
  - "It cannot, because JSDoc types work only in `.ts` files"
explain: "A JSDoc comment is a comment, so the JavaScript engine skips it and the file runs as it is. TypeScript parses the type tags for checking. That separation is what lets you add enforced types to JavaScript with no build step."
```

## @type for variables, @typedef for shapes

`@param` and `@returns` cover functions. For a variable, the tag is `@type`, written on the line above it. When you need a named object shape, the JSDoc form of an `interface`, you build it with `@typedef` and one `@property` line for each member:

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

The file has two deliberate mistakes, and the compiler catches both:

```console
$ tsc --allowJs --noEmit shapes.js
shapes.js(10,28): error TS2322: Type 'string' is not assignable to type 'number'.
shapes.js(17,19): error TS2741: Property 'age' is missing in type '{ name: string; }' but required in type 'User'.
```

`TS2322` at `(10,28)` flags `age: "36"`, a string where the `User` typedef said `number`. `TS2741` at `(17,19)` flags the object in the call `label({ name: "Grace" })`, which is missing the required `age` property. The `@typedef` created a reusable named type, and both the `@type` annotation and the `@param` referred to it by name, in the same way that two `.ts` declarations would share an `interface`. This is a complete object shape, enforced everywhere it is used and defined entirely in comments.

## Quieting the flood

Recall the flood of implicit `any` errors from the previous lesson, where the untyped shopping cart raised four errors as soon as `checkJs` looked at it. JSDoc is the precise fix. Annotate the parameters and the growing array, and the noise disappears while the real checking stays on.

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

`tsc` prints nothing and exits with status 0. The `@type {Item[]}` gave the array a real element type, so `item.price` inside `reduce` is a `number`, `total` is a `number`, and there is no implicit `any` anywhere. The file still runs as the JavaScript that it always was, and the one `book` at 12 prints as `12.00`:

```console runnable
$ tsx cart.js
12.00
```

This is the whole migration in small. For every implicit `any` error that `checkJs` reports, you add the JSDoc that answers it, and the file ends up typed without ever leaving JavaScript.

```quiz
id: jd-typedef
question: "Which JSDoc builds a reusable named object type with a required `string` `name` and a `number` `age`?"
options:
  - text: "`@typedef {object} User` followed by `@property {string} name` and `@property {number} age`, because `@typedef` declares a named type"
    correct: true
  - "`@type {User}` with the fields listed inline, because `@type` declares new types"
  - "`@interface User` with `@field` lines, because JSDoc copies the TypeScript keyword"
  - "`@param {object} User` that names each property, because `@param` describes objects"
explain: "`@typedef {object} Name` declares the type, and each `@property {T} field` adds a member, which makes it the JSDoc form of an `interface`. `@type` uses a type on a variable, and `@param` types a function parameter, so neither declares a reusable named shape."
```

## Proof the types are real: emit a .d.ts

It is fair to wonder whether JSDoc types are a weaker form of TypeScript. They are not. They are the same type system, read from a different place. The proof is that the compiler can generate a declaration file from JavaScript with JSDoc, and the output is an ordinary `.d.ts`:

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

`tsc` prints nothing and writes `name.d.ts`. It keeps the JSDoc comment and adds a fully typed signature, `fullName(first: string, last: string): string`, generated from nothing but the JSDoc. This is how a JavaScript library ships accurate types to TypeScript users without a rewrite. You annotate with JSDoc, emit with `--declaration` and publish the `.d.ts`. [[declaration-files]] covers declaration files in full. The point here is narrower, which is that a type written in a comment is a real TypeScript type.

```mistakes
- **Thinking that JSDoc types are weaker than annotations.** They compile to the same types and emit the same `.d.ts`. Prefer `.ts` syntax when a file is already `.ts`, but in a `.js` file JSDoc is the full type system.
- **Misspelling the name in a `@param` tag.** The tag must name a real parameter. `@param {number} widht` above `function area(width, height)` fails with `TS8024: JSDoc '@param' tag has name 'widht', but there is no parameter with that name.`, and `width` stays untyped, which is `TS7006`.
- **Expecting the comment to do anything at runtime.** JSDoc is only a comment. It changes what the compiler knows and never what the program does, so a wrong `@type` is a compile error, not a runtime guard.
- **Writing the members of a `@typedef` as `@param`.** `@param` is for function parameters. The fields of an object shape are `@property` lines under the `@typedef`.
```

## Practice

```task
id: jd-param-types
title: Type a function with @param
goal: |
  Work in `~/lab/migrating-js-to-ts/practice-jsdoc`. Write two plain JavaScript files, each with `// @ts-check` and a function `perimeter(width, height)` that returns `2 * (width + height)`, with both parameters and the return typed `number` in JSDoc. In `bad.js`, the call is `perimeter(4, "five")`, and in `rect.js` it is `perimeter(4, 5)`. Confirm that `bad.js` is caught as `TS2345` and that `rect.js` type-checks and runs.

  One check runs `tsc --allowJs --noEmit bad.js` and looks for `TS2345` in its output. Another runs `tsc --allowJs --noEmit rect.js`, which must report no errors. The output of `tsx rect.js` must be exactly:

  ```
  18
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-jsdoc
hints:
  - 'The type goes in braces before the name, as in `@param {number} width`.'
  - 'The first line of each file must be `// @ts-check`.'
  - 'Run it with `tsx rect.js`.'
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
  Work in `~/lab/migrating-js-to-ts/practice-jsdoc`. Write two files, each with `// @ts-check`, a `@typedef {object} Point` with `@property {number} x` and `@property {number} y`, and a function `/** @param {Point} p */ function show(p) { return p.x + "," + p.y }`. In `point.js`, the call is `show({ x: 1 })`, which is missing `y`, and in `good.js` it is `show({ x: 1, y: 2 })`. Confirm that `point.js` is caught as `TS2741` and that `good.js` type-checks and runs.

  One check runs `tsc --allowJs --noEmit point.js` and looks for `TS2741` in its output. Another runs `tsc --allowJs --noEmit good.js`, which must report no errors. The output of `tsx good.js` must be exactly:

  ```
  1,2
  ```
setup: |
  mkdir -p /home/learner/lab/migrating-js-to-ts/practice-jsdoc
hints:
  - 'Members of a `@typedef` are `@property {type} name` lines, one per field.'
  - 'Refer to the typedef by name, as in `@param {Point} p`.'
  - 'The check pipes the output of `tsc` into `grep`, which looks for `TS2741`.'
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
