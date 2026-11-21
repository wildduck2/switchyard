---
id: never-in-unions
title: never in unions
summary: "`never` is the type with no values at all, the empty set. In a union it disappears, because adding the empty set to a set of possibilities changes nothing, so `string | never` is `string`. That sounds like a quirk, but one of TypeScript's most valuable patterns depends on it. Assign the value left over after you have handled every case of a union to a `never`, and the compiler accepts it only when nothing is left. If you later add a case and forget to handle it, the assignment fails and tells you. This lesson shows why `never` drops out of a union and how to use it to prove that a switch handles every case."
minutes: 25
objectives:
  - "Explain that `never` is the empty type and disappears from a union"
  - "Use a `never` assignment to force a switch to handle every member"
  - "See the error the exhaustiveness check produces when a case is missing"
  - "Recognize `never` as the signal of an impossible state"
sources:
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-never-type
  - title: "TypeScript Handbook: Exhaustiveness checking"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#exhaustiveness-checking
  - title: "MDN: switch default"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Statements/switch
resources:
  - title: "TypeScript Handbook: Narrowing (never)"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The sections 'The never type' and 'Exhaustiveness checking' cover this lesson's material. They show why `never` appears when narrowing removes every option, and how an assignment to it checks a switch."
  - title: "TypeScript Handbook: Functions returning never"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#never
    kind: reference
    note: "The other place `never` appears, as the return type of a function that never returns normally, such as one that always throws. It explains why `never` means 'cannot happen'."
---

## The empty type disappears from a union

`never` is the type that has no values. Nothing is a `never`. Joining the empty set to any set leaves that set unchanged, so `string | never` is `string`, and `string | number | never` is `string | number`. The compiler reduces these away, and you can see it do so in the type it infers for a value:

```console runnable
$ mkdir -p ~/lab/unions-and-literals/never-in-unions

$ cd ~/lab/unions-and-literals/never-in-unions

$ cat > drop.ts <<'EOF'
declare function get(): string | never
declare function get2(): string | number | never
const r = get()
const r2 = get2()
EOF

$ tsc --declaration --emitDeclarationOnly drop.ts

$ cat drop.d.ts
declare function get(): string | never;
declare function get2(): string | number | never;
declare const r: string;
declare const r2: string | number;
```

The function signatures keep `| never` as written, but the inferred types of `r` and `r2` drop it. `get()` returns `string | never`, and the compiler infers `r` as plain `string`. `get2()` returns `string | number | never`, and `r2` is `string | number`. The empty type added nothing, so the compiler dropped it. On its own this is a small fact, but the next section builds a useful check on it.

```quiz
id: nu-empty-type
question: "What is the type `string | never` equivalent to?"
options:
  - text: "`string`, because `never` has no values to add"
    correct: true
  - "`never`, because `never` absorbs every type it touches"
  - "`string | undefined`, because `never` stands for a missing value"
  - "`any`, because the compiler cannot reduce a union that contains `never`"
explain: "`never` is the empty type, with no values, so adding it to a union changes nothing, and `string | never` reduces to `string`. An intersection works the other way. `string & never` is `never`, because nothing can be both."
```

## Using never to check exhaustiveness

When you narrow a union by handling its members one at a time, the type of what remains shrinks. Handle the last member and what remains is `never`, because there is nothing left it could be. So if you assign the remaining value to a variable typed `never`, the assignment succeeds only when you have covered every case. Cover them all, and the program compiles and runs:

```console runnable
$ cat > exhaustive.ts <<'EOF'
type Dir = "left" | "right"
function label(d: Dir): string {
  switch (d) {
    case "left":
      return "L"
    case "right":
      return "R"
    default:
      const exhaustive: never = d
      return exhaustive
  }
}
console.log(label("left"), label("right"))
EOF

$ tsc --noEmit exhaustive.ts

$ node exhaustive.ts
L R
```

After the `"left"` and `"right"` cases, only a value that is neither could reach the `default` branch. `Dir` has no third member, so by the time control reaches `default` the compiler has narrowed `d` to `never`. The assignment `const exhaustive: never = d` is legal, because `d` is `never` there. `tsc` reports nothing, and the program prints `L R`.

## When a case goes missing, never catches it

The check pays off when someone adds a member to the union and forgets a case. Add `"up"` to `Dir` but leave the switch handling only `"left"` and `"right"`. Now `"up"` can reach the `default` branch, so `d` is `"up"` there instead of `never`, and the assignment fails:

```console runnable
$ cat > missing.ts <<'EOF'
type Dir = "left" | "right" | "up"
function label(d: Dir): string {
  switch (d) {
    case "left":
      return "L"
    case "right":
      return "R"
    default:
      const exhaustive: never = d
      return exhaustive
  }
}
EOF

$ tsc --noEmit missing.ts
missing.ts(9,13): error TS2322: Type '"up"' is not assignable to type 'never'.
```

The compiler reports `TS2322` on the line of the exhaustiveness check, because `"up"` is not assignable to `never`. It is telling you that a value can still reach `default`, the `"up"` you forgot to handle. One line of code turns a forgotten case into a compile error that names the missing value. This makes the discriminated union from the previous lesson safe to extend. Tag the members, switch on the tag, and end the switch with a `never` check, so the compiler catches every case you add later.

```quiz
id: nu-exhaustive-check
question: "You add a third member to a union but a switch still handles only two, capped with `const x: never = value` in `default`. What happens?"
options:
  - text: "A compile error, because the new member's type is not assignable to `never`"
    correct: true
  - "Nothing, because `default` takes the new member"
  - "A runtime crash, because the `never` assignment throws when the new member arrives"
  - "The `never` variable widens to the new member's type, because the compiler infers it from the value"
explain: "With a case unhandled, the new member can reach `default`, so the narrowed value there has that member's type instead of `never`. Assigning it to a `never` variable fails at compile time, and the error names the value you forgot to handle."
```

```mistakes
- **Expecting `| never` to show up in a value's type.** It reduces away, so `string | never` is `string`. You see it only where someone wrote it by hand, such as a signature.
- **Confusing `never` with `void` or `undefined`.** `void` is the return type of a function that returns nothing useful, and `undefined` is a type with one value. `never` has no values at all and marks the impossible.
- **Skipping the `default` exhaustiveness guard.** Without it, a forgotten case can slip through to runtime unnoticed. The `const x: never = value` line turns it into a compile error.
- **Confusing union and intersection with `never`.** In a union `never` disappears, so `string | never` is `string`. In an intersection it wins, so `string & never` is `never`.
```

## Practice

```task
id: nu-exhaustive-switch
title: Cap a switch with a never check
goal: |
  Work in `~/lab/unions-and-literals/never-in-unions`. Write `signal.ts` with `type Signal = "stop" | "go"` and a function `code(s: Signal)` that returns `0` for `"stop"` and `1` for `"go"`, with a `default` branch that assigns the remaining value to `const exhaustive: never = s` and returns it. Because both cases are handled, it compiles and runs. Print both results:

  ```
  0
  1
  ```
setup: |
  mkdir -p /home/learner/lab/unions-and-literals/never-in-unions
hints:
  - 'The `default` branch holds `const exhaustive: never = s` then `return exhaustive`.'
  - 'Return a number from each case, since the return type is `number`.'
  - 'Print the `"stop"` call first.'
checks:
  - name: The exhaustive switch runs
    run: cd /home/learner/lab/unions-and-literals/never-in-unions && node signal.ts
    expect: |
      0
      1
solution: |
  cd ~/lab/unions-and-literals/never-in-unions
  cat > signal.ts <<'EOF'
  type Signal = "stop" | "go"
  function code(s: Signal): number {
    switch (s) {
      case "stop":
        return 0
      case "go":
        return 1
      default:
        const exhaustive: never = s
        return exhaustive
    }
  }
  console.log(code("stop"))
  console.log(code("go"))
  EOF
  node signal.ts
```

```task
id: nu-catch-missing-case
title: Let never catch a missing case
goal: |
  Still in `~/lab/unions-and-literals/never-in-unions`, write `broken.ts` with `type Signal = "stop" | "go" | "slow"` (three members), but a switch that handles only `"stop"` and `"go"`, still ending with `const exhaustive: never = s` in `default`. Run `tsc --noEmit broken.ts`, capture the output into `err.txt` and confirm that the compiler reported `TS2322` for the unhandled `"slow"`.
setup: |
  mkdir -p /home/learner/lab/unions-and-literals/never-in-unions
hints:
  - 'Add `"slow"` to the union but do not add a `case "slow"`.'
  - 'Keep the `default` branch `const exhaustive: never = s`.'
  - 'Capture both streams: `tsc --noEmit broken.ts > err.txt 2>&1`.'
checks:
  - name: The missing case was caught at compile time
    run: cd /home/learner/lab/unions-and-literals/never-in-unions && grep -q 'TS2322' err.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/unions-and-literals/never-in-unions
  cat > broken.ts <<'EOF'
  type Signal = "stop" | "go" | "slow"
  function code(s: Signal): number {
    switch (s) {
      case "stop":
        return 0
      case "go":
        return 1
      default:
        const exhaustive: never = s
        return exhaustive
    }
  }
  EOF
  tsc --noEmit broken.ts > err.txt 2>&1 || true
  cat err.txt
```
