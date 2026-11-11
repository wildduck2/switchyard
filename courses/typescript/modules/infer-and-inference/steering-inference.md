---
id: steering-inference
title: "Steering inference"
summary: "Inference reads every site, which is usually what you want — but sometimes one argument should decide a type parameter and another should merely be checked against it. Two tools steer it: `NoInfer<T>` marks a position as 'check here, do not infer here', so another site wins; and explicit type arguments skip inference entirely, pinning the parameter to the type you name. This lesson takes the leak that happens when two sites both contribute, fixes it with `NoInfer`, and then shows explicit type arguments overriding inference to widen a value's type on purpose."
minutes: 23
objectives:
  - "Spot a type parameter widening because a second argument is also an inference site"
  - "Block one site with `NoInfer<T>` so another site decides the type"
  - "Pin a type parameter with explicit type arguments"
  - "Choose between steering with `NoInfer` and overriding with explicit arguments"
  - "Widen a value's type deliberately with an explicit type argument"
sources:
  - title: "TypeScript Handbook: The NoInfer utility type"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html#noinfertype
  - title: "TypeScript 5.4 release notes: The NoInfer Utility Type"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-5-4.html#the-noinfer-utility-type
resources:
  - title: "TypeScript Handbook: Type Inference"
    url: https://www.typescriptlang.org/docs/handbook/type-inference.html
    kind: docs
    note: "The inference mechanism these tools steer. Read it first if 'inference site' is not yet second nature; this lesson is about overriding the defaults it describes."
  - title: "TypeScript Handbook: Using Type Parameters Explicitly"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-types
    kind: reference
    note: "The `f<Type>(arg)` syntax that skips inference. The module [[generics]] introduced it; here it becomes a deliberate steering tool, not just a fallback for when inference fails."
---

## The leak: every site contributes

When a type parameter appears in two arguments, both are inference sites, and both contribute to the result. That is sometimes wrong. Consider a function that takes a value and a fallback of the same type — you want the *first* argument to decide the type and the fallback to merely be checked against it. But with both as plain `C`, the fallback leaks in:

```console runnable
$ mkdir -p ~/lab/infer-and-inference

$ cd ~/lab/infer-and-inference

$ cat > leak.ts <<'EOF'
function paint<C extends string>(color: C, fallback: C): C {
  return color
}
const a = paint("red", "blue")
const bad: "red" = a
EOF

$ tsc --noEmit leak.ts
leak.ts(5,7): error TS2322: Type '"blue" | "red"' is not assignable to type '"red"'.
```

The last line reveals what `C` became: `"blue" | "red"`, a *union* of both arguments. Both sites contributed, so the fallback `"blue"` widened the type beyond the `"red"` you passed as the real value. That is rarely what you mean — the fallback was supposed to follow the value's type, not help define it.

## NoInfer removes a site

`NoInfer<T>` is the fix. Wrap the fallback's type in it and that position stops being an inference site: the compiler still *checks* the argument against `C`, but no longer *infers* `C` from it. Now only the first argument decides the type:

```console runnable
$ cat > steer.ts <<'EOF'
function paint<C extends string>(color: C, fallback: NoInfer<C>): C {
  return color
}
const a = paint("red", "blue")
EOF

$ tsc --noEmit steer.ts
steer.ts(4,24): error TS2345: Argument of type '"blue"' is not assignable to parameter of type '"red"'.
```

With `NoInfer<C>`, the first argument fixes `C` to `"red"`, and the fallback is checked against it — `"blue"` is not `"red"`, so it is correctly rejected. The leak is gone: the fallback can no longer widen `C`, only conform to it. (You met `NoInfer` first in [[generic-constraints-and-defaults]]; here the point is that it is a *steering* tool — it chooses which site wins.)

```quiz
id: steer-noinfer
question: "What does wrapping a parameter's type in `NoInfer<C>` do?"
options:
  - text: "Stops that position from being an inference site, so the argument is checked but does not help decide `C`"
    correct: true
  - "Forces the argument to be inferred first"
  - "Makes the parameter optional"
  - "Widens `C` to `unknown`"
explain: "`NoInfer<C>` removes a position as an inference source. The compiler still type-checks the argument against `C`, but `C` is decided by the other, un-marked sites. It is how you make one argument lead and another follow."
```

## Explicit type arguments override inference

`NoInfer` steers which site wins; explicit type arguments skip inference altogether. Write the type in angle brackets at the call and the compiler uses it verbatim, ignoring what the arguments would have inferred:

```console runnable
$ cat > explicit.ts <<'EOF'
declare function pair<T>(a: T, b: T): T
const r = pair<string | number>("x", 1)
const bad: boolean = r
EOF

$ tsc --noEmit explicit.ts
explicit.ts(3,7): error TS2322: Type 'string | number' is not assignable to type 'boolean'.
```

Without the explicit `<string | number>`, `pair("x", 1)` would have failed — the first argument would fix `T` to `"x"` and reject `1`. The explicit type argument overrides that: `T` is `string | number`, both arguments fit, and `r` is `string | number` (the third line only reveals it). You are telling the compiler the answer instead of letting it infer one.

That override is useful at runtime, not just for silencing errors. An explicit type argument can widen a value's type so you can do more with it later — here, build an array that accepts both strings and numbers from a single starting value:

```console runnable
$ cat > collect.ts <<'EOF'
function collect<T>(first: T): T[] {
  return [first]
}
const mixed = collect<string | number>("a")
mixed.push(1)
console.log(mixed)
EOF

$ node collect.ts
[ 'a', 1 ]
```

Inferred from `"a"` alone, `T` would be `string` and `mixed.push(1)` would be an error. The explicit `<string | number>` widens `mixed` to `(string | number)[]`, so pushing a number is allowed, and the array holds both at runtime. The type argument changed what the program is allowed to do.

```quiz
id: steer-explicit
question: "Why does `collect<string | number>(\"a\")` allow `mixed.push(1)` when `collect(\"a\")` would not?"
options:
  - text: "The explicit type argument sets `T` to `string | number`, so `mixed` is `(string | number)[]`"
    correct: true
  - "`push` ignores the element type"
  - "The string `\"a\"` is inferred as `string | number` automatically"
  - "Explicit type arguments disable type checking"
explain: "Inference from `\"a\"` alone gives `T = string`. The explicit `<string | number>` overrides that, widening `mixed` to `(string | number)[]`, which accepts a number. The override deliberately changes the value's type."
```

```mistakes
- **Letting a fallback widen the real type.** Two parameters of plain `C` are both inference sites, so the fallback unions into `C`. Wrap the fallback in `NoInfer<C>` to make it follow rather than lead.
- **Confusing `NoInfer` with a constraint.** `NoInfer<C>` does not restrict what `C` can be; it only stops that position from *inferring* `C`. The constraint `C extends string` is a separate thing.
- **Reaching for `as` when an explicit type argument is the tool.** If a call infers too narrow a type, `f<Wider>(arg)` fixes it honestly. An assertion on the result would hide the real type instead of setting it.
- **Over-steering.** Most calls infer correctly and need neither tool. Reach for `NoInfer` or explicit arguments only when inference genuinely picks the wrong type.
```

## Practice

```task
id: steer-fix-leak
title: Stop a fallback from widening the type
goal: |
  Work in `~/lab/infer-and-inference`. Write `fallback.ts` with a function `function withDefault<T extends string>(value: T, fallback: NoInfer<T>): T` that returns `value`, then a call `const r = withDefault("on", "off")`.

  Because `NoInfer<T>` stops the fallback from being an inference site, `T` is fixed to `"on"` by the first argument and the mismatched fallback is rejected. Run `tsc --noEmit fallback.ts` and confirm:

  ```
  fallback.ts(4,29): error TS2345: Argument of type '"off"' is not assignable to parameter of type '"on"'.
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'Wrap the fallback parameter type in `NoInfer<T>`.'
  - 'The first argument `"on"` fixes `T`; the fallback must match it.'
  - 'The function body returns `value`.'
checks:
  - name: NoInfer fixes T to the first argument and rejects the fallback
    run: cd /home/learner/lab/infer-and-inference && tsc --noEmit fallback.ts 2>&1 | grep -q "parameter of type '\"on\"'" && echo ok
    expect: ok
solution: |
  cd ~/lab/infer-and-inference
  cat > fallback.ts <<'EOF'
  function withDefault<T extends string>(value: T, fallback: NoInfer<T>): T {
    return value
  }
  const r = withDefault("on", "off")
  EOF
  tsc --noEmit fallback.ts
```

```task
id: steer-explicit-widen
title: Widen a value with an explicit type argument
goal: |
  Still in `~/lab/infer-and-inference`, write `widen.ts` with a function `function box<T>(value: T): T[]` that returns `[value]`, then use an explicit type argument to make a `(string | number)[]` from a string, push a number into it, and print the result.

  The file must type-check, and running it must print exactly:

  ```
  [ 'id', 7 ]
  ```
setup: |
  mkdir -p /home/learner/lab/infer-and-inference
hints:
  - 'Call `box<string | number>("id")` so the array accepts both types.'
  - 'Without the explicit argument, `T` would infer as `string` and the push would fail.'
  - 'Push `7` and `console.log` the array.'
checks:
  - name: The file type-checks
    run: cd /home/learner/lab/infer-and-inference && tsc --noEmit widen.ts && echo clean
    expect: clean
  - name: The widened array holds both a string and a number
    run: cd /home/learner/lab/infer-and-inference && node widen.ts
    expect: "[ 'id', 7 ]"
solution: |
  cd ~/lab/infer-and-inference
  cat > widen.ts <<'EOF'
  function box<T>(value: T): T[] {
    return [value]
  }
  const items = box<string | number>("id")
  items.push(7)
  console.log(items)
  EOF
  tsc --noEmit widen.ts
  node widen.ts
```
