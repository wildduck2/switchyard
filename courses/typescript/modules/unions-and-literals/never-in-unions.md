---
id: never-in-unions
title: never in unions
summary: "`never` is the type with no values at all — the empty set. In a union it simply disappears, because adding the empty set to a set of possibilities changes nothing: `string | never` is just `string`. That sounds like a quirk, but it powers one of TypeScript's most valuable patterns. Assign the value left over after you have handled every case of a union to a `never`, and the compiler will accept it only when nothing is left — so if you ever add a case and forget to handle it, the assignment fails and tells you. This lesson shows why `never` drops out of a union and how to use it to make a switch provably exhaustive."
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
  - title: "TypeScript Handbook: Narrowing — never"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The sections 'The never type' and 'Exhaustiveness checking', which together are the whole of this lesson: why `never` appears when narrowing removes every option, and how an assignment to it checks a switch."
  - title: "TypeScript Handbook: Functions returning never"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html#never
    kind: reference
    note: "The other place `never` shows up — the return type of a function that never returns normally, such as one that always throws. Useful background for why `never` means 'cannot happen'."
---

## The empty type disappears from a union

`never` is the type that has no values — nothing is a `never`. That makes it the identity element of a union: joining the empty set to any set leaves that set unchanged. So `string | never` is exactly `string`, and `string | number | never` is exactly `string | number`. The compiler reduces these away. You can watch it do so by reading the type it infers for a value:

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

The function signatures keep `| never` in their written form, but look at the inferred types of `r` and `r2`: `get()` returns `string | never`, and the compiler infers `r` as plain `string` — the `never` is gone. `get2()` returns `string | number | never`, and `r2` is `string | number`. The empty type contributed nothing and was dropped. On its own this is a small fact; its value is what it enables next.

```quiz
id: nu-empty-type
question: "What is the type `string | never` equivalent to?"
options:
  - text: "`string`"
    correct: true
  - "`never`"
  - "`string | undefined`"
  - "`any`"
explain: "`never` is the empty type — it has no values — so adding it to a union changes nothing. `string | never` reduces to `string`. (An intersection is the opposite: `string & never` is `never`, because nothing can be both.)"
```

## Using never to check exhaustiveness

Here is the payoff. When you narrow a union by handling its members one at a time, the type of what remains shrinks. Handle the last member and what remains is `never` — there is nothing left it could be. So if you assign the remaining value to a variable typed `never`, the assignment succeeds precisely when you have covered every case. Cover them all, and the program runs:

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

$ node exhaustive.ts
L R
```

After the `"left"` and `"right"` cases, the `default` branch can only be reached by a value that is neither — and since `Dir` has no third member, the compiler has narrowed `d` to `never` by the time control reaches `default`. The assignment `const exhaustive: never = d` is therefore legal, because `d` really is `never` there. The switch compiles and runs, printing `L R`.

## When a case goes missing, never catches it

The check earns its keep the day someone adds a member to the union and forgets a case. Add `"up"` to `Dir` but leave the switch handling only `"left"` and `"right"`, and now the `default` branch can be reached by `"up"` — so `d` is `"up"`, not `never`, and the assignment fails:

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

`TS2322`, right where the exhaustiveness check sits: `"up"` is not assignable to `never`. The compiler is telling you that a value can still reach `default` — the `"up"` you forgot to handle. One line of code turned "I added a case and hope I updated every switch" into a compile error that names the missed value. This is the discriminated union from the previous lesson made safe to extend: tag the members, switch on the tag, and cap the switch with a `never` check so the compiler guards every future case for you.

```quiz
id: nu-exhaustive-check
question: "You add a third member to a union but a switch still handles only two, capped with `const x: never = value` in `default`. What happens?"
options:
  - text: "A compile error: the new member's type is not assignable to `never`"
    correct: true
  - "Nothing — the switch silently ignores the new member"
  - "A runtime crash when the new member is passed"
  - "The new member is automatically handled by `default`"
explain: "With a case unhandled, `default` is now reachable by the new member, so the narrowed value there is that member's type, not `never`. Assigning it to a `never` variable fails at compile time — the error names the value you forgot to handle."
```

```mistakes
- **Expecting `| never` to show up in a value's type.** It reduces away: `string | never` is `string`. You will only ever see it written in a signature you typed by hand.
- **Confusing `never` with `void` or `undefined`.** `void` is a function that returns nothing useful; `undefined` has one value; `never` has *no* values and marks the impossible.
- **Skipping the `default` exhaustiveness guard.** Without it, a forgotten case fails silently at runtime. The `const x: never = value` line turns it into a compile error.
- **Confusing union and intersection with `never`.** In a union `never` disappears (`string | never` is `string`); in an intersection it dominates (`string & never` is `never`).
```

## Practice

```task
id: nu-exhaustive-switch
title: Cap a switch with a never check
goal: |
  Work in `~/lab/unions-and-literals/never-in-unions`. Write `signal.ts` with `type Signal = "stop" | "go"` and a function `code(s: Signal)` that returns `0` for `"stop"` and `1` for `"go"`, with a `default` branch that assigns the remaining value to `const exhaustive: never = s` and returns it. Because both cases are handled, it compiles and runs. Print both:

  ```
  0
  1
  ```
setup: |
  mkdir -p /home/learner/lab/unions-and-literals/never-in-unions
hints:
  - 'The `default` branch holds `const exhaustive: never = s` then `return exhaustive`.'
  - 'Return a number from each case; the function return type is `number`.'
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
  Still in `~/lab/unions-and-literals/never-in-unions`, write `broken.ts` with `type Signal = "stop" | "go" | "slow"` — three members — but a switch that handles only `"stop"` and `"go"`, still capped with `const exhaustive: never = s` in `default`. Run `tsc --noEmit broken.ts`, capture the output into `err.txt`, and confirm `TS2322` — the exhaustiveness check catching the unhandled `"slow"`.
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
