---
id: truthiness-and-equality-narrowing
title: Truthiness and equality narrowing
summary: "Two everyday checks also narrow. A truthiness test (`if (value)`) removes the falsy members of a union, which is how you remove `null` and `undefined` before using a value. Remember that `0`, `\"\"`, `NaN` and `false` are falsy too and are removed with them. An equality test (`===` or `!==` against a literal) narrows a union of literals to the one you matched, or removes the one you ruled out. This lesson removes `null` with a truthiness guard, runs into the falsy trap and fixes it with `!== undefined`, and narrows a string-literal union by comparing it with a value."
minutes: 24
objectives:
  - "Strip `null` and `undefined` from a union with a truthiness guard"
  - "Explain why a truthiness check also removes `0`, `\"\"`, `NaN` and `false`"
  - "Fix the falsy trap by narrowing with `!== undefined` instead"
  - "Narrow a literal union by comparing with `===`"
  - "Remove a member from a union with `!==`"
sources:
  - title: "TypeScript Handbook: Truthiness narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#truthiness-narrowing
  - title: "TypeScript Handbook: Equality narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#equality-narrowing
  - title: "MDN: Strict equality"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Strict_equality
resources:
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
    kind: docs
    note: "The chapter these two guards come from. Read the truthiness and equality sections side by side to see when each is the right tool."
  - title: "MDN: Truthy"
    url: https://developer.mozilla.org/en-US/docs/Glossary/Truthy
    kind: reference
    note: "The full list of falsy values a truthiness guard removes: `false`, `0`, `-0`, `0n`, `\"\"`, `null`, `undefined` and `NaN`. Everything else is truthy."
---

## A truthiness guard strips null

When a value might be `null`, strict null checking, from [[values-and-primitive-types]], makes the compiler track that possibility and refuse the value until you have ruled `null` out. Call a method on a `string | null` and the compiler stops you:

```console runnable
$ mkdir -p ~/lab/narrowing/truthy

$ cd ~/lab/narrowing/truthy

$ cat > shout-broken.ts <<'EOF'
function shout(label: string | null): string {
  return label.toUpperCase()
}
EOF

$ tsc --noEmit --strict shout-broken.ts
shout-broken.ts(2,10): error TS18047: 'label' is possibly 'null'.
```

`TS18047` means the value is possibly null. The compiler points at `label`, not the method, because the value itself might be `null`, and `null.toUpperCase()` throws. `strictNullChecks` is part of `strict`, which TypeScript 7 turns on by default, so `--strict` in the command only makes it explicit. With `strictNullChecks` turned off, the compiler would ignore `null` and the bug would ship. An `if (label)` guard fixes it. Inside the branch, the falsy `null` has been removed and `label` is a plain `string`:

```console runnable
$ cat > shout.ts <<'EOF'
function shout(label: string | null): string {
  if (label) {
    return label.toUpperCase()
  }
  return "(none)"
}
console.log(shout("hi"))
console.log(shout(null))
EOF

$ tsc --noEmit --strict shout.ts

$ node shout.ts
HI
(none)
```

`tsc` prints nothing, so the guard satisfied the compiler. `"hi"` is truthy, so it took the `if` and came back as `HI`. `null` is falsy, so it skipped the `if` and fell through to `"(none)"`. A truthiness check is the shortest way to remove `null` and `undefined` before using a value.

## The falsy trap

A truthiness guard removes more than `null` and `undefined`. It removes every falsy value, which means `false`, `0`, `-0`, `0n`, `""` and `NaN` as well. That becomes a trap as soon as a valid value is falsy. Guard a `number | undefined` with `if (n)` and the valid number `0` is thrown out with the `undefined`:

```console runnable
$ cat > label-truthy.ts <<'EOF'
function label(n: number | undefined): string {
  if (n) {
    return "got " + n
  }
  return "none"
}
console.log(label(5))
console.log(label(0))
console.log(label(undefined))
EOF

$ node label-truthy.ts
got 5
none
none
```

`label(0)` returned `none`, not `got 0`. The `0` is falsy, so the truthiness test treated it like a missing value. The compiler cannot help here, because the types are fine and the logic is wrong. The fix is to say what you mean. Narrow against `undefined` with `!==`, which removes only `undefined` and keeps `0`:

```console runnable
$ cat > label-defined.ts <<'EOF'
function label(n: number | undefined): string {
  if (n !== undefined) {
    return "got " + n
  }
  return "none"
}
console.log(label(5))
console.log(label(0))
console.log(label(undefined))
EOF

$ node label-defined.ts
got 5
got 0
none
```

Now `label(0)` returns `got 0`. Use a truthiness guard only when every falsy value means "absent". When `0`, `""` or `false` is a real value you must keep, narrow with an explicit `!== null` or `!== undefined` instead.

```quiz
id: te-falsy-list
question: "`if (value)` where `value` is `number | undefined`. Which inputs take the `else` branch?"
options:
  - text: "`0`, `NaN` and `undefined`, because the truthiness check removes every falsy value"
    correct: true
  - "Only `undefined`, because every number is a real value"
  - "Only `undefined` and `NaN`, because `0` is a valid number"
  - "None of them, because a `number | undefined` cannot be falsy"
explain: "A truthiness guard removes every falsy value, and `0` and `NaN` are falsy. So `0`, `NaN` and `undefined` all fall to the `else`. To keep `0`, narrow with `!== undefined` instead of a bare truthiness test."
```

## Equality narrowing against a literal

An equality test against a literal narrows a union of literals. Inside `if (d === "north")`, the compiler knows `d` is `"north"`. After the `if`, which returns, the compiler has removed `"north"` and left the other three members:

```console runnable
$ cat > step.ts <<'EOF'
type Dir = "north" | "south" | "east" | "west"
function step(d: Dir): string {
  if (d === "north") {
    return "up"
  }
  return "elsewhere"
}
console.log(step("north"))
console.log(step("east"))
EOF

$ tsc --noEmit step.ts

$ node step.ts
up
elsewhere
```

`"north"` matched and returned `up`. `"east"` did not, so it reached `elsewhere`. The opposite test is `!==`, which removes the compared member. Inside `if (d !== "north") { ... }` the type is `"south" | "east" | "west"`, and only the `else` sees `"north"`. Equality narrowing is also what makes a `switch` over string tags work, which the discriminated-union lesson later in this module relies on. It has a less obvious form too. Comparing two variables, as in `if (x === y)`, narrows both to the type they share, because the comparison can be true only when they hold a common value.

```quiz
id: te-equality
question: "`type Dir = \"north\" | \"south\" | \"east\" | \"west\"`. Inside `if (d !== \"north\") { ... }`, what is the type of `d`?"
options:
  - text: "`\"south\" | \"east\" | \"west\"`, because `!==` removes the compared member"
    correct: true
  - "`\"north\"`, because the test names `\"north\"`"
  - "`Dir`, because `!==` does not narrow"
  - "`string`, because a comparison widens the literal type"
explain: "`!==` against a literal removes that member inside the branch. `\"north\"` is ruled out, leaving the other three. The `else` branch is where `d` would be `\"north\"`."
```

```mistakes
- **Using a truthiness guard on a value whose `0`, `""` or `false` is valid.** It discards the real value along with the absent one, with no error. Narrow with `!== null` or `!== undefined` when a falsy value is valid.
- **Forgetting that `NaN` is falsy.** `if (n)` drops `NaN` too, and `NaN === NaN` is always false, so you cannot test for it with `===`. Use `Number.isNaN(n)`.
- **Forgetting that `== null` also matches `undefined`.** Loose equality treats `null` and `undefined` as equal, so `x != null` removes both, and TypeScript narrows it that way. Use `===` or `!==` when you mean only one of them.
- **Expecting `if (value)` to check an object's contents.** For an object union it removes only `null` and `undefined`. An empty object `{}` is truthy and stays, because truthiness is about presence, not shape.
```

## Practice

```task
id: te-shout
title: Strip null with a guard
goal: |
  Work in `~/lab/narrowing/truthy`. Write `greet.ts` with a function `greet(name: string | null): string` that returns `"hello " + name` when `name` is present and `"hello guest"` when it is not. Use a truthiness guard so the file type-checks under strict null checking.

  Confirm it type-checks with `tsc --noEmit --strict greet.ts`, then print `greet("Ada")` and `greet(null)`:

  ```
  hello Ada
  hello guest
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/truthy
hints:
  - 'Guard with `if (name) { return "hello " + name }`.'
  - 'After the guard, `name` is `null` or the empty string, so return `"hello guest"`.'
  - 'Strict null checking is what makes the guard necessary. TypeScript 7 turns it on by default, and `--strict` in the check makes that explicit.'
checks:
  - name: The function type-checks under strict
    run: cd /home/learner/lab/narrowing/truthy && tsc --noEmit --strict greet.ts && echo clean
    expect: clean
  - name: Present and absent names are handled
    run: cd /home/learner/lab/narrowing/truthy && node greet.ts
    expect: |
      hello Ada
      hello guest
solution: |
  cd ~/lab/narrowing/truthy
  cat > greet.ts <<'EOF'
  function greet(name: string | null): string {
    if (name) {
      return "hello " + name
    }
    return "hello guest"
  }
  console.log(greet("Ada"))
  console.log(greet(null))
  EOF
  tsc --noEmit --strict greet.ts && echo clean
  node greet.ts
```

```task
id: te-keep-zero
title: Keep a valid zero
goal: |
  Still in `~/lab/narrowing/truthy`, write `score.ts` with a function `score(n: number | undefined): string` that returns `"score " + n` when `n` is a real number (including `0`) and `"no score"` only when `n` is `undefined`. A truthiness guard would wrongly drop `0`, so narrow with `!== undefined`.

  The output must treat `0` as a real score:

  ```
  score 5
  score 0
  no score
  ```
setup: |
  mkdir -p /home/learner/lab/narrowing/truthy
hints:
  - 'Narrow with `if (n !== undefined) { ... }`, not `if (n)`.'
  - 'Call `score(5)`, `score(0)` and `score(undefined)` in that order.'
  - '`0` is falsy, so a bare truthiness check would send it to `"no score"`, which is the bug to avoid.'
checks:
  - name: Zero is kept as a real score
    run: cd /home/learner/lab/narrowing/truthy && node score.ts
    expect: |
      score 5
      score 0
      no score
  - name: It type-checks under strict
    run: cd /home/learner/lab/narrowing/truthy && tsc --noEmit --strict score.ts && echo clean
    expect: clean
  - name: It narrows against undefined, not truthiness
    run: cd /home/learner/lab/narrowing/truthy && grep -Eq 'n !== undefined' score.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/narrowing/truthy
  cat > score.ts <<'EOF'
  function score(n: number | undefined): string {
    if (n !== undefined) {
      return "score " + n
    }
    return "no score"
  }
  console.log(score(5))
  console.log(score(0))
  console.log(score(undefined))
  EOF
  node score.ts
  tsc --noEmit --strict score.ts && echo clean
```
