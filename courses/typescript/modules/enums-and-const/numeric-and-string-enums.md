---
id: numeric-and-string-enums
title: "Numeric and string enums"
summary: "An enum is TypeScript's own named set of constants. It is the first TypeScript feature in this course that is more than a type, because it compiles to a JavaScript object that exists at runtime. This lesson declares a numeric enum and watches the compiler number its members, then declares a string enum and reads the JavaScript emitted for each. It explains the reverse mapping, the `Enum[0]` lookup that a numeric enum builds and a string enum leaves out, and why an enum file has to be compiled before you can run it."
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
    note: "The immediately-invoked function expression the compiler wraps an enum in. In the emitted code, `(function (E) { ... })(E || (E = {}))` is the pattern that fills the enum object."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: reference
    note: "The types you met earlier erase to nothing at runtime. An enum is the exception, and this lesson's first section is about that contrast."
---

## A type that is also a value

Every type you have written so far, such as a `string`, a union or an interface, is erased when TypeScript compiles to JavaScript. It guides the compiler and then disappears. An *enum* is different. It is a named collection of constants, and it leaves an object behind in the output. So an enum name works in two places, as a type in an annotation and as a value you read at runtime.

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

`Direction` is now both a type, in `const d: Direction`, and a value, in `Direction.Up`. That sets enums apart from everything before them in one more way. You cannot run this file with `node` the way you ran earlier lessons:

```console runnable
$ node dir.ts
```
```text
SyntaxError [ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX]: TypeScript enum is not supported in strip-only mode
```

Node runs a `.ts` file by stripping the types out and executing what is left. That works when the types are the only TypeScript-specific thing in the file. An enum compiles to runtime code, so it cannot be stripped, and Node refuses it. [[running-typescript]] ran an enum with `tsx`, which transforms the code instead of stripping it. This module compiles enum files with `tsc` and runs the JavaScript, so you can read what the compiler emits:

```console runnable
$ tsc dir.ts

$ node dir.js
0
3
Up
```

`Direction.Up` is `0`, and `Direction.Right` is `3`, the fourth member counting from zero. The surprising line is the last one, where `Direction[0]` is the string `"Up"`. That lookup is the *reverse mapping*, and the next section shows where it comes from.

## Reading the emitted object

Open the JavaScript the compiler wrote. It is the clearest way to see what an enum is:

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

The enum became an object filled in by an immediately-invoked function. Take one line, `Direction[Direction["Up"] = 0] = "Up"`. The inner `Direction["Up"] = 0` sets the forward mapping from name to number and evaluates to `0`. The outer assignment uses that `0` as a key to set `Direction[0] = "Up"`, the reverse mapping from number back to name. A numeric enum builds both directions, which is why `Direction[0]` gave you `"Up"`.

```quiz
id: nse-reverse-mapping
question: "For `enum Direction { Up, Down }`, what is `Direction[0]` at runtime?"
options:
  - text: "`\"Up\"`, because a numeric enum stores a reverse mapping from value back to name"
    correct: true
  - "`0`, because the index and the value are the same"
  - "`undefined`, because only member names are keys"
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

`HttpStatus` gives every member its own explicit value, which is the natural choice when the numbers mean something, like HTTP status codes. `Priority` sets only `Low = 1`. `Medium` and `High` have no value, so the compiler auto-increments them to `2` and `3`. An enum with no initializers at all, like `Direction`, is the special case where the first member is an implicit `0`.

## String enums

A member can hold a string instead of a number. Strings do not auto-increment, because the compiler cannot guess the next string, so every member of a string enum needs its own explicit value:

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

`Status.Active` is the string `"ACTIVE"`. String enums are usually the better choice, because the value describes itself. A log line or a network payload carrying `"ACTIVE"` tells you what it means, and a bare `0` does not. Read the emitted object to see the one way they differ from numeric enums:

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

Only the forward direction is there, as in `Status["Active"] = "ACTIVE"`. There is no reverse mapping. A string enum does not write `Status["ACTIVE"] = "Active"`, so you cannot look up a name from a string value the way a numeric enum looks up a name from a number. The compiler leaves it out on purpose. A string value can equal another member's name, so a reverse entry could overwrite a forward one, and the lookup is rarely useful.

```quiz
id: nse-string-no-reverse
question: "Why does a string enum have no reverse mapping, while a numeric one does?"
options:
  - text: "Because the compiler leaves it out on purpose, since string values can collide with member names and the lookup is rarely needed"
    correct: true
  - "Because string enums are erased at runtime, so there is no object to map"
  - "Because strings cannot be object keys, so the reverse entry has nowhere to go"
  - "Because the reverse map exists at runtime but TypeScript hides it from the type"
explain: "A numeric enum emits both forward and reverse entries. A string enum emits only forward ones, by design, so there is a forward `Active` to `\"ACTIVE\"` but no `\"ACTIVE\"` back to `Active`."
```

```mistakes
- **Running an enum with `node file.ts`.** It fails with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`, because an enum cannot be stripped. Compile with `tsc` and run the emitted `.js`.
- **Leaving a string enum member without a value.** Only numeric members auto-increment. `enum S { A = "a", B }` is an error, `TS1061`, so give `B` its own string.
- **Expecting `StringEnum[value]` to return the name.** String enums have no reverse mapping. Only numeric enums let you index by the value.
- **Choosing a numeric enum when the number is meaningless.** A bare `0` in a log tells the reader nothing. Prefer a string enum unless the number itself carries meaning, like a status code.
```

## Practice

```task
id: nse-weekday
title: Declare a numeric enum and read a member
goal: |
  Work in `~/lab/enums-and-const/numeric`. Write `week.ts` with an enum `Weekday` whose members are `Monday`, `Tuesday` and `Wednesday`, with no initializers, then print `Weekday.Tuesday` and `Weekday[0]`.

  Because an enum emits runtime code, compile with `tsc week.ts` and run `node week.js`. The output must be exactly:

  ```
  1
  Monday
  ```
setup: |
  mkdir -p /home/learner/lab/enums-and-const/numeric
hints:
  - 'With no initializers, `Monday` is `0` and `Tuesday` is `1`.'
  - '`Weekday[0]` uses the reverse mapping, so it returns the member name.'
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
  Still in `~/lab/enums-and-const/numeric`, write `level.ts` with a string enum `Level` whose members are `Low = "low"`, `Medium = "medium"` and `High = "high"`. Print `Level.High`.

  Compile and run it. The output must be exactly:

  ```
  high
  ```

  Then confirm the emitted JavaScript has no reverse mapping. `level.js` must not contain the text `"high"] =`, which a reverse entry would produce.
setup: |
  mkdir -p /home/learner/lab/enums-and-const/numeric
hints:
  - 'Every member of a string enum needs its own value, because none auto-increment.'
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
