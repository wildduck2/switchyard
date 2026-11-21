---
id: the-non-null-assertion
title: "The non-null assertion"
summary: "The non-null assertion is a postfix `!` that removes `null` and `undefined` from a value's type without checking anything at runtime. This lesson shows that `x!` compiles to nothing, the `TS18047` error it silences and the `TypeError` it invites when the value is null. It also shows the one place it reads naturally, a `Map.get` or other lookup you know succeeded, and why a narrowing check or a `??` default is almost always the safer choice."
minutes: 20
objectives:
  - "Use a postfix `!` to drop `null` and `undefined` from a type"
  - "Explain that `!` is erased and performs no runtime check"
  - "Recognize the `TS18047` error that `!` silences"
  - "See the `TypeError` a wrong `!` causes at runtime"
  - "Prefer a narrowing check or `??` default over `!`"
sources:
  - title: "TypeScript 2.0 release notes: Non-null assertion operator"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-0.html#non-null-assertion-operator
  - title: "TypeScript Handbook: strictNullChecks"
    url: https://www.typescriptlang.org/tsconfig/#strictNullChecks
  - title: "MDN: Map.prototype.get"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Map/get
resources:
  - title: "TypeScript 2.0 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-0.html
    kind: reference
    note: "The release that introduced both strict null checking and the `!` operator that pokes a hole in it. The non-null-assertion section is the precise reference."
  - title: "MDN: Nullish coalescing operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Nullish_coalescing
    kind: reference
    note: "The `??` operator, the safe alternative to `!` when a value might be absent. It supplies a default instead of promising the absence away."
---

## What the `!` does

With `strictNullChecks` on, as it is by default, a value typed `string | null` cannot be used as a `string` until you rule out the `null`. The usual way is a check. The *non-null assertion* is a shortcut that skips the check. A postfix `!` tells the compiler to drop `null` and `undefined` from the type, on your word that they are not there.

```console runnable
$ mkdir -p ~/lab/type-guards-and-assertions/the-non-null-assertion

$ cd ~/lab/type-guards-and-assertions/the-non-null-assertion

$ cat > len.ts <<'EOF'
function len(s: string | null): number {
  return s!.length
}
console.log(len("duck"))
EOF

$ node len.ts
4
```

`s` is `string | null`, but `s!` is `string`, so `.length` is allowed. Like an `as` assertion, the `!` is erased. It emits no runtime code, performs no check and converts nothing. It only changes what the compiler believes. Here the belief is correct, because `"duck"` is not null, so the program prints `4`.

## What it silences

Remove the `!` and you see the error it was suppressing:

```console runnable
$ cat > unchecked.ts <<'EOF'
function len(s: string | null): number {
  return s.length
}
EOF

$ tsc --noEmit --strict unchecked.ts
unchecked.ts(2,10): error TS18047: 's' is possibly 'null'.
```

`TS18047` says `s` could be `null`, and reading `.length` off `null` crashes. The compiler is stopping the same bug that `!` promises will not happen. That is the trade. `!` is a claim that the value is present, and the compiler believes you instead of proving it.

```quiz
id: nn-erased
question: "What does the `!` in `s!.length` do at runtime?"
options:
  - text: "Nothing, because it is erased and only removes `null` and `undefined` from the compile-time type"
    correct: true
  - "It throws if `s` is null, because it works like an assertion function"
  - "It replaces `null` with a default value, because it works like `??`"
  - "It converts `s` to a string, because `!` coerces the value"
explain: "The non-null assertion is a compile-time-only operator. It emits no code, performs no check and only narrows the type. If the value is null, the next operation crashes."
```

## The risk you take

When the claim is wrong, the `!` gives you the crash the compiler tried to prevent, now at runtime and with no warning:

```console runnable
$ cat > crash.ts <<'EOF'
function len(s: string | null): number {
  return s!.length
}
console.log(len(null))
EOF

$ node crash.ts
```
```text
TypeError: Cannot read properties of null (reading 'length')
```

The `!` promised `s` was not null, `null` was passed anyway, and `.length` threw. Nothing in the type system caught it, because you told the type system to look away. So `!` is a sharp tool, a silent override with no runtime safety net of its own.

## Where it reads naturally

The honest use of `!` is for a value you know is present but the type cannot prove, most often a lookup. `Map.get` returns `V | undefined` because the key might be missing, even right after you set it:

```console runnable
$ cat > map-err.ts <<'EOF'
const scores = new Map<string, number>([["ada", 10]])
const n: number = scores.get("ada")
console.log(n)
EOF

$ tsc --noEmit --strict map-err.ts
map-err.ts(2,7): error TS2322: Type 'number | undefined' is not assignable to type 'number'.
  Type 'undefined' is not assignable to type 'number'.
```

`get` is typed `number | undefined`, so assigning it to a `number` is `TS2322`. You know `"ada"` is in the map, so a `!` states that:

```console runnable
$ cat > map-ok.ts <<'EOF'
const scores = new Map<string, number>([["ada", 10]])
const n: number = scores.get("ada")!
console.log(n * 2)
EOF

$ node map-ok.ts
20
```

`scores.get("ada")!` is `number`, and the program prints `20`. This is the defensible case, because the key is a literal you just inserted, so the `undefined` branch cannot happen. The DOM has the same pattern, `document.getElementById("root")!`, which [[the-dom-types]] covers.

## Prefer a check or a default

Even in the lookup case, `!` is rarely the best answer, because it protects nothing if your assumption later becomes false. Two alternatives handle the absent value. A `??` default turns the missing case into a fallback:

```console runnable
$ cat > safe.ts <<'EOF'
const scores = new Map<string, number>([["ada", 10]])
const n = scores.get("ada") ?? 0
console.log(n * 2)
EOF

$ node safe.ts
20
```

`scores.get("ada") ?? 0` is also `number` and prints `20`, and if the key were missing it would use `0` instead of crashing. The other alternative is a narrowing check, as in `const v = scores.get("ada"); if (v !== undefined) { ... }`, which [[narrowing]] covers. Use `!` only when neither a default nor a check makes sense and you are certain the value is there. Everywhere else, handling the absence is better than promising it away.

```quiz
id: nn-prefer
question: "A value is `number | undefined` and might be absent. What is usually better than `value!`?"
options:
  - text: "A `?? default` or a narrowing check, because both handle the absent case instead of promising it away"
    correct: true
  - "Casting it with `as number`, because a cast checks the value"
  - "Wrapping it in another `!`, because two assertions cancel out"
  - "Disabling `strictNullChecks`, because then the value cannot be absent"
explain: "`!` silences the compiler but does nothing at runtime, so an absent value still crashes. `??` supplies a fallback, and a narrowing check branches on the absence. Both are safe, while `!` is only a promise."
```

```mistakes
- **Using `!` to silence an error you have not reasoned about.** It removes the warning and keeps the bug. Use it only when you can say why the value cannot be null or undefined.
- **Thinking `!` checks or defaults the value.** It does neither, because it is erased. For a real fallback use `??`, and to branch, narrow with a check.
- **Chaining `!` through a deep path, like `a!.b!.c!`.** Each one is a separate unproven promise. One wrong link is a runtime crash, so prefer optional chaining or a guard.
- **Confusing `!` with `!=` or the boolean `!`.** The non-null assertion is a `!` after a value, as in `x!`. The prefix `!x` negates, and `!=` compares.
```

## Practice

```task
id: nn-map-get
title: Assert a known map lookup
goal: |
  Work in `~/lab/type-guards-and-assertions/the-non-null-assertion`. Write `scores.ts` that builds `const scores = new Map<string, number>([["ada", 10]])`. Read `"ada"` with a non-null assertion so the result is typed `number` rather than `number | undefined`, and print the value doubled.

  The output must be exactly:

  ```
  20
  ```
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/the-non-null-assertion
hints:
  - '`Map.get` returns `number | undefined`, and the `!` drops the `undefined`.'
  - 'Write `const n = scores.get("ada")!`.'
  - 'Then print `n * 2`.'
checks:
  - name: The lookup is asserted non-null and doubled
    run: cd /home/learner/lab/type-guards-and-assertions/the-non-null-assertion && node scores.ts
    expect: "20"
  - name: It uses a non-null assertion on the lookup
    run: cd /home/learner/lab/type-guards-and-assertions/the-non-null-assertion && grep -qF 'get("ada")!' scores.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/the-non-null-assertion
  cat > scores.ts <<'EOF'
  const scores = new Map<string, number>([["ada", 10]])
  const n = scores.get("ada")!
  console.log(n * 2)
  EOF
  node scores.ts
```

```task
id: nn-prefer-default
title: Replace the assertion with a safe default
goal: |
  Still in `~/lab/type-guards-and-assertions/the-non-null-assertion`, write `safe.ts` that reads `"ada"` from the same map but, instead of a `!`, supplies a default of `0` with `??` so the result is a `number` even if the key is missing. Print the value doubled.

  The output must be exactly:

  ```
  20
  ```
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/the-non-null-assertion
hints:
  - 'Use `scores.get("ada") ?? 0`.'
  - 'This keeps the type `number` and handles a missing key safely.'
  - 'The file must not use a `!` on the lookup.'
checks:
  - name: The default keeps the type a number and prints the doubled value
    run: cd /home/learner/lab/type-guards-and-assertions/the-non-null-assertion && node safe.ts
    expect: "20"
  - name: It uses a nullish default, not a non-null assertion
    run: cd /home/learner/lab/type-guards-and-assertions/the-non-null-assertion && grep -qF '?? 0' safe.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/the-non-null-assertion
  cat > safe.ts <<'EOF'
  const scores = new Map<string, number>([["ada", 10]])
  const n = scores.get("ada") ?? 0
  console.log(n * 2)
  EOF
  node safe.ts
```
