---
id: default-type-parameters
title: Default type parameters
summary: "A type parameter can carry a default, written `<T = string>`, so a caller who omits the argument gets the default instead of an error. This is what lets `Array` be written `Array` as often as `Array<number>` in older code, and it is how a library offers a sensible fallback while still allowing an override. This lesson gives a default to an interface and a function, sees the default fill in when the argument is omitted, overrides it, and meets the ordering rule: a required type parameter may not follow one that has a default."
minutes: 22
objectives:
  - "Give a type parameter a default with `<T = SomeType>`"
  - "Omit the argument and get the default type"
  - "Override the default by supplying the argument"
  - "Combine a default on an interface and on a function"
  - "Order parameters so a required one never follows a defaulted one"
sources:
  - title: "TypeScript Handbook: Generic Parameter Defaults"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-parameter-defaults
  - title: "TypeScript 2.3 release notes: Generic parameter defaults"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-3.html#generic-parameter-defaults
  - title: "MDN: Array.prototype.push()"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Array/push
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: docs
    note: "The generics chapter. Defaults sit alongside constraints, which the next part of the course covers in [[generic-constraints-and-defaults]]; a default and a constraint can be combined."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: reference
    note: "Background on the built-in generic types like `Array<T>`. Many of them have no default, which is why you almost always write their argument."
---

## A fallback for an omitted argument

The previous lesson showed that referring to a generic type without its argument is an error. A **default** removes that error for the common case: give the type parameter a fallback with `= SomeType`, and a caller who omits the argument gets the default.

```console runnable
$ mkdir -p ~/lab/generics

$ cd ~/lab/generics

$ cat > defaults.ts <<'EOF'
interface Container<T = string> {
  value: T
}

const a: Container = { value: "duck" }
const b: Container<number> = { value: 42 }

function makeArray<T = number>(): T[] {
  return []
}

const nums = makeArray()
const strs = makeArray<string>()

console.log(a.value, b.value)
EOF

$ tsc --declaration --emitDeclarationOnly defaults.ts

$ cat defaults.d.ts
interface Container<T = string> {
    value: T;
}
declare const a: Container;
declare const b: Container<number>;
declare function makeArray<T = number>(): T[];
declare const nums: number[];
declare const strs: string[];
```

`Container<T = string>` has a default. `const a: Container` omits the argument and is accepted — `T` falls back to `string`, so `a.value` must be a string. `const b: Container<number>` overrides the default. The function `makeArray<T = number>()` does the same for a return-only parameter: `makeArray()` would otherwise be `unknown[]` (the previous lesson), but with a default it is `number[]`, and `makeArray<string>()` overrides to `string[]`. A default turns "you must name the argument" into "name it only when you want something other than the fallback."

```console runnable
$ node defaults.ts
duck 42
```

```quiz
id: dtp-fallback
question: "With `interface Container<T = string>`, what is the type of `value` in `const a: Container = { value: \"duck\" }`?"
options:
  - text: "`string` — the argument is omitted, so `T` falls back to the default `string`"
    correct: true
  - "`unknown`, because no argument was supplied"
  - "`any`, because defaults disable checking"
  - "It is an error — the argument is required"
explain: "A default supplies the type when the caller omits the argument. `Container` with no argument uses `T = string`, so `value` is `string`. Without the default this would be the TS2314 'requires 1 type argument' error."
```

## A default that uses an earlier parameter

A default can even refer to an earlier type parameter, which is useful when one type is usually derived from another. But that points at the one rule defaults impose on ordering: just like a function's optional parameters, a type parameter with a default may not be followed by one without. A required parameter after a defaulted one is an error:

```console runnable
$ cat > order.ts <<'EOF'
function bad<T = string, U>(a: T, b: U): void {}
EOF

$ tsc --noEmit order.ts
order.ts(1,26): error TS2706: Required type parameters may not follow optional type parameters.
```

`TS2706` is the ordering rule: once a parameter has a default it is "optional", and an optional parameter cannot be followed by a required one — the compiler could not tell which argument you meant if you supplied only some. The fix is to put the defaulted parameters last: `function ok<U, T = string>(a: T, b: U)`. Required first, defaulted after, exactly as with value parameters.

```quiz
id: dtp-order
question: "Why does `function bad<T = string, U>(a: T, b: U)` fail with TS2706?"
options:
  - text: "A required type parameter (`U`) follows a defaulted one (`T`); defaulted parameters must come last"
    correct: true
  - "A function cannot have two type parameters"
  - "`U` is missing a default"
  - "`void` return types forbid generics"
explain: "A type parameter with a default is optional, and an optional parameter may not be followed by a required one — the same rule as value parameters. Reorder so required parameters come first: `<U, T = string>`."
```

```mistakes
- **Thinking a default removes the need to ever write the argument.** It only supplies a fallback. You still write `Container<number>` whenever you want something other than the default.
- **Putting a defaulted parameter before a required one.** `<T = string, U>` is TS2706. Required parameters first, defaulted ones last.
- **Defaulting to `any`.** `<T = any>` brings back everything `any` costs you. Default to a real type like `string` or `unknown`, not `any`.
- **Confusing a default with a constraint.** `<T = string>` sets a fallback; it does not restrict what `T` can be. Restricting `T` is `extends`, the subject of the next part of the course.
```

## Practice

```task
id: dtp-default-used
title: A function with a defaulted type parameter
goal: |
  Work in `~/lab/generics`. Write `makebag.ts` with `function makeBag<T = string>(): T[]` returning `[]`. Call it once with no argument (`const bag = makeBag()`), push `"hello"`, and print it; then call `makeBag<number>()`, push `1`, and print that:

  ```
  [ 'hello' ]
  [ 1 ]
  ```

  Then emit a declaration file and confirm `bag` is `string[]` (the default filled in) while the number call is `number[]`.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Give the parameter a default: `<T = string>`.'
  - '`makeBag()` with no argument uses the default `string`.'
  - '`makeBag<number>()` overrides it.'
checks:
  - name: Both bags print
    run: cd /home/learner/lab/generics && node makebag.ts
    expect: |
      [ 'hello' ]
      [ 1 ]
  - name: The default fills the omitted argument
    run: cd /home/learner/lab/generics && tsc --declaration --emitDeclarationOnly makebag.ts && grep -q 'string\[\]' makebag.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generics
  cat > makebag.ts <<'EOF'
  function makeBag<T = string>(): T[] {
    return []
  }

  const bag = makeBag()
  bag.push("hello")
  console.log(bag)

  const nums = makeBag<number>()
  nums.push(1)
  console.log(nums)
  EOF
  node makebag.ts
  tsc --declaration --emitDeclarationOnly makebag.ts
```

```task
id: dtp-bad-order
title: Watch the ordering rule reject a required parameter
goal: |
  Still in `~/lab/generics`, write `shelf.ts` with an interface `Shelf<T = string, U>` that has `item: T` and `owner: U`. Confirm the compiler rejects it — a required type parameter (`U`) follows a defaulted one (`T`).

  Run `tsc --noEmit shelf.ts` and confirm the error is `TS2706`.
setup: |
  mkdir -p /home/learner/lab/generics
hints:
  - 'Put the default on the first parameter: `<T = string, U>`.'
  - '`U` has no default and comes after `T`, which does.'
  - 'The error code is TS2706.'
checks:
  - name: The required parameter after a defaulted one is rejected
    run: cd /home/learner/lab/generics && tsc --noEmit shelf.ts 2>&1 | grep -q 'TS2706' && echo caught
    expect: caught
solution: |
  cd ~/lab/generics
  cat > shelf.ts <<'EOF'
  interface Shelf<T = string, U> {
    item: T
    owner: U
  }
  EOF
  tsc --noEmit shelf.ts
```
