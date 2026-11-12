---
id: numeric-and-string-enums
title: "Numeric and string enums"
summary: "An enum is TypeScript's own named set of constants, and it is the first construct in this course that is more than a type: it compiles to a real JavaScript object you can hold at runtime. This lesson declares a numeric enum and watches the compiler auto-number its members, declares a string enum, reads the emitted JavaScript for each, and explains the reverse mapping — the `Enum[0]` lookup a numeric enum builds and a string enum deliberately does not — along with why an enum file has to be compiled before you can run it."
minutes: 25
objectives:
  - "Declare a numeric enum and read the values the compiler assigns"
  - "Set explicit initializers and watch later members auto-increment"
  - "Declare a string enum and give every member an explicit value"
  - "Read the JavaScript an enum compiles to, and find the reverse mapping"
  - "Explain why an enum must be compiled, unlike the types you have run directly"
sources:
  - title: "TypeScript Handbook: Enums"
    url: https://www.typescriptlang.org/docs/handbook/enums.html
  - title: "TypeScript Handbook: Enums at runtime and reverse mappings"
    url: https://www.typescriptlang.org/docs/handbook/enums.html#enums-at-runtime
  - title: "Node.js: Running TypeScript natively"
    url: https://nodejs.org/api/typescript.html
resources:
  - title: "MDN: IIFE"
    url: https://developer.mozilla.org/en-US/docs/Glossary/IIFE
    kind: docs
    note: "The immediately-invoked function expression the compiler wraps an enum in. Reading the emitted code, that `(function (E) { ... })(E || (E = {}))` is the pattern that fills the enum object."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: reference
    note: "The types you met earlier erase to nothing at runtime. An enum is the exception, and the contrast is the point of this lesson's first section."
---

## A type that is also a value

Every type you have written so far — a `string`, a union, an interface — is erased when TypeScript compiles to JavaScript. It guides the compiler and then vanishes. An **enum** is different. It is a named collection of constants, and it leaves a real object behind in the output, so an enum name is usable in two worlds at once: as a type in an annotation, and as a value you read at runtime.

Declare one with the `enum` keyword. Give it members and nothing else, and the compiler numbers them for you, starting at `0`:

```console runnable
$ mkdir -p ~/lab/enums-and-const/numeric

$ cd ~/lab/enums-and-const/numeric

$ cat > dir.ts <<'EOF'
enum Direction {
  Up,
  Down,
  Left,
  Right,
}
const d: Direction = Direction.Up
console.log(d)
console.log(Direction.Right)
console.log(Direction[0])
EOF
```

`Direction` is now both a type — `const d: Direction` annotates `d` — and a value — `Direction.Up` reads a member. But there is a catch that sets enums apart from everything before them. You cannot run this file with `node` the way you ran earlier lessons:

```console runnable
$ node dir.ts
```
```text
SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript enum is not supported in strip-only mode
```

Node runs a `.ts` file by **stripping** the types out and executing what is left. That works when the types are the only TypeScript-specific thing in the file. An enum is not a type that can be stripped — it compiles to runtime code — so Node refuses it. To run an enum, you compile the file to JavaScript first and run that:

```console runnable
$ tsc dir.ts

$ node dir.js
0
3
Up
```

`Direction.Up` is `0`, `Direction.Right` is `3` (the fourth member, counting from zero), and — the surprising line — `Direction[0]` is the string `"Up"`. That last lookup is the **reverse mapping**, and the next section shows where it comes from.

## Reading the emitted object

Open the JavaScript the compiler wrote. This is the clearest way to understand what an enum actually is:

```console runnable
$ cat dir.js
"use strict";
var Direction;
(function (Direction) {
    Direction[Direction["Up"] = 0] = "Up";
    Direction[Direction["Down"] = 1] = "Down";
    Direction[Direction["Left"] = 2] = "Left";
    Direction[Direction["Right"] = 3] = "Right";
})(Direction || (Direction = {}));
const d = Direction.Up;
console.log(d);
console.log(Direction.Right);
console.log(Direction[0]);
```

The enum became an object built up inside an immediately-invoked function. Look at one line: `Direction[Direction["Up"] = 0] = "Up"`. The inner `Direction["Up"] = 0` sets the forward mapping — name to number — and returns `0`, which the outer assignment uses as a key to set `Direction[0] = "Up"`, the reverse mapping — number back to name. A numeric enum builds both directions, which is why `Direction[0]` gave you `"Up"`.

```quiz
id: nse-reverse-mapping
question: "For `enum Direction { Up, Down }`, what is `Direction[0]` at runtime?"
options:
  - text: "`\"Up\"` — a numeric enum stores a reverse mapping from value back to name"
    correct: true
  - "`0` — the index and the value are the same"
  - "`undefined` — only names are keys"
  - "It throws, because `0` is not a member name"
explain: "A numeric enum compiles to an object with both forward (`Up` to `0`) and reverse (`0` to `Up`) entries. Indexing by the number returns the member name as a string."
```

## Explicit initializers and auto-increment

You do not have to accept `0, 1, 2`. Give a member an explicit number and the compiler continues counting from there for any members you leave blank:

```console runnable
$ cat > http.ts <<'EOF'
enum HttpStatus {
  OK = 200,
  NotFound = 404,
  Teapot = 418,
}
enum Priority {
  Low = 1,
  Medium,
  High,
}
console.log(HttpStatus.NotFound)
console.log(Priority.Medium)
console.log(Priority.High)
EOF

$ tsc http.ts

$ node http.js
404
2
3
```

`HttpStatus` gives every member its own explicit value — the natural choice when the numbers mean something, like HTTP status codes. `Priority` sets only `Low = 1`; `Medium` and `High` are blank, so the compiler auto-increments them to `2` and `3`. An enum with no initializers at all, like `Direction`, is just the special case where the first member is an implicit `0`.

## String enums

A member can hold a string instead of a number. When it does, there is no auto-increment — the compiler cannot guess the next string — so **every** member of a string enum needs its own explicit value:

```console runnable
$ cat > status.ts <<'EOF'
enum Status {
  Active = "ACTIVE",
  Inactive = "INACTIVE",
}
console.log(Status.Active)
EOF

$ tsc status.ts

$ node status.js
ACTIVE
```

`Status.Active` is the string `"ACTIVE"`. String enums are usually the better choice, because the value is self-describing: a log line or a network payload carrying `"ACTIVE"` tells you what it means, where a bare `0` does not. Read the emitted object and you will see the one way they differ from numeric enums:

```console runnable
$ cat status.js
"use strict";
var Status;
(function (Status) {
    Status["Active"] = "ACTIVE";
    Status["Inactive"] = "INACTIVE";
})(Status || (Status = {}));
console.log(Status.Active);
```

Only the forward direction is there — `Status["Active"] = "ACTIVE"`. There is **no** reverse mapping. A string enum does not write `Status["ACTIVE"] = "Active"`, so you cannot look a string value back to its name the way a numeric enum lets you look a number back. The compiler leaves it out on purpose: a reverse map from arbitrary strings would be easy to collide and rarely useful.

```quiz
id: nse-string-no-reverse
question: "Why does a string enum have no reverse mapping, while a numeric one does?"
options:
  - text: "The compiler omits it deliberately — a reverse map from arbitrary strings is collision-prone and rarely needed"
    correct: true
  - "String enums are erased at runtime, so there is no object to map"
  - "Reverse mappings exist for both; the lesson is wrong"
  - "A string enum stores the reverse map but hides it from TypeScript"
explain: "A numeric enum emits both forward and reverse entries. A string enum emits only forward ones, by design — so there is a forward `Active` to `\"ACTIVE\"` but no `\"ACTIVE\"` back to `Active`."
```

```mistakes
- **Running an enum with `node file.ts`.** It fails with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX` — an enum is not strippable. Compile with `tsc` and run the emitted `.js`.
- **Leaving a string enum member without a value.** Only numeric members auto-increment. `enum S { A = "a", B }` is an error; give `B` its own string.
- **Expecting `StringEnum[value]` to return the name.** String enums have no reverse mapping. Only numeric enums let you index by the value.
- **Reaching for a numeric enum when the number is meaningless.** A bare `0` in a log tells no one anything. Prefer a string enum unless the number itself carries meaning, like a status code.
```

## Practice

```task
id: nse-weekday
title: Declare a numeric enum and read a member
goal: |
  Work in `~/lab/enums-and-const/numeric`. Write `week.ts` with an enum `Weekday` whose members are `Monday`, `Tuesday`, `Wednesday` with no initializers, then print `Weekday.Tuesday` and `Weekday[0]`.

  Because an enum emits runtime code, compile with `tsc week.ts` and run `node week.js`. The output must be exactly:

  ```
  1
  Monday
  ```
setup: |
  mkdir -p /home/learner/lab/enums-and-const/numeric
hints:
  - 'With no initializers, `Monday` is `0`, `Tuesday` is `1`.'
  - '`Weekday[0]` is the reverse mapping — it returns the member name.'
  - 'Run it with `tsc week.ts && node week.js`, not `node week.ts`.'
checks:
  - name: The enum compiles and prints the member value and its reverse mapping
    run: cd /home/learner/lab/enums-and-const/numeric && tsc week.ts && node week.js
    expect: |
      1
      Monday
solution: |
  cd ~/lab/enums-and-const/numeric
  cat > week.ts <<'EOF'
  enum Weekday {
    Monday,
    Tuesday,
    Wednesday,
  }
  console.log(Weekday.Tuesday)
  console.log(Weekday[0])
  EOF
  tsc week.ts
  node week.js
```

```task
id: nse-string-enum
title: Declare a string enum
goal: |
  Still in `~/lab/enums-and-const/numeric`, write `level.ts` with a string enum `Level` whose members are `Low = "low"`, `Medium = "medium"`, `High = "high"`. Print `Level.High`.

  Compile and run it. The output must be exactly:

  ```
  high
  ```

  Then confirm the emitted JavaScript has no reverse mapping — `level.js` must not contain the text `"high"] =` (which a reverse entry would produce).
setup: |
  mkdir -p /home/learner/lab/enums-and-const/numeric
hints:
  - 'Every string-enum member needs its own value; none auto-increment.'
  - 'Compile with `tsc level.ts`, then `node level.js`.'
  - 'Read `level.js`: it should hold only forward entries like `Level["High"] = "high"`.'
checks:
  - name: The string enum prints its value
    run: cd /home/learner/lab/enums-and-const/numeric && tsc level.ts && node level.js
    expect: high
  - name: The emitted object has no reverse mapping
    run: cd /home/learner/lab/enums-and-const/numeric && tsc level.ts && grep -q '"high"\] =' level.js && echo reverse || echo forward-only
    expect: forward-only
solution: |
  cd ~/lab/enums-and-const/numeric
  cat > level.ts <<'EOF'
  enum Level {
    Low = "low",
    Medium = "medium",
    High = "high",
  }
  console.log(Level.High)
  EOF
  tsc level.ts
  node level.js
```
