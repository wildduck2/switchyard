---
id: union-types
title: Union types
summary: "A union type says a value is one of several types — `string | number` means a string or a number, and nothing else. It is the way TypeScript models a value that genuinely varies: an id that is sometimes text and sometimes a count, a result that is a value or an error. The catch, and the point of this lesson, is that until you narrow it you may use only the members every branch of the union shares, because the compiler cannot know which one you hold."
minutes: 20
objectives:
  - "Write a union type with `|` to say a value is one of several types"
  - "Assign any member of the union to a value of that type"
  - "Use only the members all branches share, until you narrow"
  - "Read the error the compiler gives when you touch a non-shared member"
sources:
  - title: "TypeScript Handbook: Union Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#union-types
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
  - title: "MDN: typeof operator"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/typeof
resources:
  - title: "TypeScript Handbook: Working with Union Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#working-with-union-types
    kind: docs
    note: "The rule that you may only use what every member shares, and the narrowing that unlocks the rest. The second half of this page is the whole story of why a union needs a check before you use it."
  - title: "MDN: Data types"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Guide/Data_structures
    kind: reference
    note: "The runtime kinds of value a union combines. A union is a compile-time idea; at runtime each value is still one concrete type."
---

## One of several types

A **union type** describes a value that may be any one of a set of types. You write it with a vertical bar `|` between the members:

```console runnable
$ mkdir -p ~/lab/unions-and-literals/union-types

$ cd ~/lab/unions-and-literals/union-types

$ cat > id.ts <<'EOF'
let id: string | number
id = "abc"
id = 7
console.log(id)
function pad(x: string | number): string {
  return x.toString().padStart(4, "0")
}
console.log(pad(7))
console.log(pad("ab"))
EOF

$ node id.ts
7
0007
00ab
```

`id` is typed `string | number`, so both `"abc"` and `7` are legal assignments — each is one of the two members. The `pad` function accepts the same union as a parameter. This is the everyday use of a union: a value whose type honestly varies, modelled exactly, instead of reaching for `any` and giving up checking entirely.

A union is not limited to two members, and the members need not be primitives — `string | number | boolean`, or a union of object types, or a mix. You will build unions of object shapes later in this module.

## You may use only what every member shares

Here is the rule that makes unions safe, and trips up everyone once. When a value is `string | number`, the compiler does not know which one it is at any given line. So it lets you use only the properties and methods that **both** `string` and `number` have. `toString()` exists on both, which is why `pad` could call it. A method that exists on only one member is rejected:

```console runnable
$ cat > shout.ts <<'EOF'
function shout(x: string | number) {
  return x.toUpperCase()
}
EOF

$ tsc --noEmit shout.ts
shout.ts(2,12): error TS2339: Property 'toUpperCase' does not exist on type 'string | number'.
  Property 'toUpperCase' does not exist on type 'number'.
```

`toUpperCase` is a string method; a `number` has no such thing. The compiler reports `TS2339` and, on the second line, tells you exactly which member of the union fails: `number`. This is not the compiler being difficult — if it let the call through and `x` happened to be `7` at runtime, the program would crash. The union forces you to prove which type you hold before you use type-specific behaviour.

The way to prove it is **narrowing** — a `typeof x === "string"` check, for instance, after which the compiler knows `x` is a `string` inside that branch and lets you call `toUpperCase`. Narrowing is the whole of the module [[narrowing]]; here, just see the wall the union puts up, and why.

```quiz
id: ut-shared-members
question: "A value is typed `string | number`. Which can you do without narrowing first?"
options:
  - text: "Call `.toString()` on it, because both `string` and `number` have it"
    correct: true
  - "Call `.toUpperCase()` on it"
  - "Call `.toFixed(2)` on it"
  - "Nothing at all until you narrow"
explain: "Before narrowing, you may use only the members every branch of the union shares. `toString()` exists on both `string` and `number`, so it is allowed. `toUpperCase` (string-only) and `toFixed` (number-only) each require narrowing first."
```

```quiz
id: ut-why-error
question: "Why does `x.toUpperCase()` on a `string | number` report TS2339?"
options:
  - text: "`number` has no `toUpperCase`, and the compiler cannot prove `x` is not a number at that line"
    correct: true
  - "`toUpperCase` was removed in TypeScript 7"
  - "Unions cannot have methods called on them ever"
  - "The string is empty"
explain: "A union only exposes members common to all its branches. `toUpperCase` is string-only, so calling it on `string | number` is unsafe — `x` might be a number. Narrow with a `typeof` check first."
```

```mistakes
- **Reaching for `any` instead of a union.** `let id: any` turns off checking; `let id: string | number` keeps it. Model the real set of types.
- **Calling a type-specific method without narrowing.** `(x: string | number).toUpperCase()` is TS2339. Check `typeof x === "string"` first.
- **Thinking a union is the *intersection* of members.** It is the opposite: a union value is *one* member, so you get only the *shared* API, not the combined one.
- **Widening a union to `string` to silence an error.** That throws away the number case. Narrow instead, and keep both.
```

## Practice

```task
id: ut-format-id
title: Accept a string-or-number id
goal: |
  Work in `~/lab/unions-and-literals/union-types`. Write `tag.ts` with a function `tag(id: string | number)` that returns the string `#` followed by the id — using only a member both types share (`toString()`), with no narrowing.

  Call `tag(7)` then `tag("x9")` and print both:

  ```
  #7
  #x9
  ```
setup: |
  mkdir -p /home/learner/lab/unions-and-primitive 2>/dev/null; mkdir -p /home/learner/lab/unions-and-literals/union-types
hints:
  - 'The parameter type is `string | number`.'
  - '`"#" + id.toString()` uses `toString`, which both members have.'
  - 'Print the number call first.'
checks:
  - name: Both ids format through the shared method
    run: cd /home/learner/lab/unions-and-literals/union-types && node tag.ts
    expect: |
      #7
      #x9
solution: |
  cd ~/lab/unions-and-literals/union-types
  cat > tag.ts <<'EOF'
  function tag(id: string | number): string {
    return "#" + id.toString()
  }
  console.log(tag(7))
  console.log(tag("x9"))
  EOF
  node tag.ts
```

```task
id: ut-catch-nonshared
title: Let the union catch an unsafe call
goal: |
  Still in `~/lab/unions-and-literals/union-types`, write `unsafe.ts` with a function that takes a `string | number` and calls `.toFixed(1)` on it — a number-only method. Run `tsc --noEmit unsafe.ts`, capture the output into `err.txt`, and confirm the compiler reported `TS2339` — the union refusing an unsafe call.
setup: |
  mkdir -p /home/learner/lab/unions-and-literals/union-types
hints:
  - 'Write `function f(x: string | number) { return x.toFixed(1) }`.'
  - 'Capture both streams: `tsc --noEmit unsafe.ts > err.txt 2>&1`.'
  - 'tsc exits non-zero on the error, so add `|| true` if you chain.'
checks:
  - name: The union rejected the number-only method
    run: cd /home/learner/lab/unions-and-literals/union-types && grep -q 'TS2339' err.txt && echo ok
    expect: ok
solution: |
  cd ~/lab/unions-and-literals/union-types
  cat > unsafe.ts <<'EOF'
  function f(x: string | number) {
    return x.toFixed(1)
  }
  EOF
  tsc --noEmit unsafe.ts > err.txt 2>&1 || true
  cat err.txt
```
