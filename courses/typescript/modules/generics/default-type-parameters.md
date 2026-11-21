---
id: default-type-parameters
title: Default type parameters
summary: "A type parameter can carry a default, written `<T = string>`, so a use that leaves out the argument gets the default instead of an error. A library can offer a fallback this way and still allow an override, and it can add a type parameter to an existing type without breaking code that never wrote one. This lesson gives a default to an interface and a function, watches the default fill in and get overridden, shows that inference wins over a default, and covers the ordering rule that a required type parameter may not follow one with a default."
minutes: 22
objectives:
  - "Give a type parameter a default with `<T = SomeType>`"
  - "Omit the argument and get the default type"
  - "Override the default by supplying the argument"
  - "Know that a default applies only when inference has nothing to read"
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
    note: "The generics chapter. Defaults sit alongside constraints, which [[generic-constraints-and-defaults]] covers next, and the two can be combined."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: reference
    note: "Background on built-in generic types like `Array<T>`. Most of them have no default, so you write their argument every time."
---

## A fallback for an omitted argument

The generic-interfaces-and-aliases lesson showed that referring to a generic type without its argument is an error. A *default* removes that error. Give the type parameter a fallback with `= SomeType`, and a use that leaves out the argument gets the default:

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

`Container<T = string>` has a default. `const a: Container` leaves out the argument and is accepted, with `T` falling back to `string`, so `a.value` must be a string. The declaration file keeps `Container` as the source wrote it, and the default still applies there. `const b: Container<number>` overrides the default. The function `makeArray<T = number>()` does the same for a return-only parameter. Without the default, `makeArray()` would be `unknown[]`, as the previous lesson showed, and with it the result is `number[]`. `makeArray<string>()` overrides the default and gets `string[]`. With a default, you name the argument only when you want something other than the fallback.

Defaults also let a library add a type parameter without breaking anyone. `Uint8Array` gained one in TypeScript 5.7, `Uint8Array<TArrayBuffer extends ArrayBufferLike = ArrayBufferLike>`, and because of the default every existing `Uint8Array` annotation kept compiling. `Array<T>` has no default, which is why a bare `Array` is `TS2314`.

```console runnable
$ node defaults.ts
duck 42
```

A default fills a type parameter only when nothing else does. When the call has an argument to infer from, inference wins:

```console runnable
$ cat > wrapdefault.ts <<'EOF'
function wrap<T = string>(value: T): T[] {
  return [value]
}

const fromArg = wrap(1)
EOF

$ tsc --declaration --emitDeclarationOnly wrapdefault.ts

$ cat wrapdefault.d.ts
declare function wrap<T = string>(value: T): T[];
declare const fromArg: number[];
```

`wrap(1)` infers `T` as `number` from the argument, so `fromArg` is `number[]` and the default `string` is never used.

```quiz
id: dtp-fallback
question: "With `interface Container<T = string>`, what is the type of `value` in `const a: Container = { value: \"duck\" }`?"
options:
  - text: "`string`, because the argument is left out and `T` falls back to the default"
    correct: true
  - "`unknown`, because no argument was supplied"
  - "`\"duck\"`, because `T` is inferred from the value"
  - "An error, because a generic type always needs its argument"
explain: "A default supplies the type when the caller omits the argument. `Container` with no argument uses `T = string`, so `value` is `string`. Without the default this would be the TS2314 'requires 1 type argument' error."
```

## A default that uses an earlier parameter

A default can refer to a type parameter declared before it, which helps when one type usually matches another:

```console runnable
$ cat > pairdefault.ts <<'EOF'
interface Pair<K, V = K> {
  key: K
  value: V
}

const same: Pair<string> = { key: "id", value: "a1" }
const mixed: Pair<string, number> = { key: "count", value: 3 }

console.log(same, mixed)
EOF

$ tsc --noEmit pairdefault.ts

$ node pairdefault.ts
{ key: 'id', value: 'a1' } { key: 'count', value: 3 }
```

`Pair<string>` leaves out `V`, so `V` takes its default, `K`, which is `string` here. `Pair<string, number>` names both, so `value` is a number. A default can only refer to parameters declared before it, and `interface Pair<K = V, V = string>` is `TS2744`, which says type parameter defaults can only reference previously declared type parameters.

## Required parameters come first

Defaults also fix the order of type parameters. As with a function's optional parameters, a type parameter with a default may not be followed by one without:

```console runnable
$ cat > order.ts <<'EOF'
function bad<T = string, U>(a: T, b: U): void {}
EOF

$ tsc --noEmit order.ts
order.ts(1,26): error TS2706: Required type parameters may not follow optional type parameters.
```

A parameter with a default is optional, and an optional parameter cannot be followed by a required one, so the compiler reports `TS2706`. If you supplied only some of the type arguments, it could not tell which ones you meant. The fix is to put the defaulted parameters last, as in `function ok<U, T = string>(a: T, b: U)`, the same order value parameters follow.

```quiz
id: dtp-order
question: "Why does `function bad<T = string, U>(a: T, b: U)` fail with TS2706?"
options:
  - text: "A required type parameter, `U`, follows a defaulted one, `T`, and defaulted parameters must come last"
    correct: true
  - "Defaults are allowed on interfaces and aliases but not on functions"
  - "A default must name another type parameter, not a concrete type like `string`"
  - "Each type parameter must appear in the return type"
explain: "A type parameter with a default is optional, and an optional parameter may not be followed by a required one, the same rule as for value parameters. Reorder so required parameters come first, as in `<U, T = string>`, or give `U` a default too."
```

```mistakes
- **Thinking a default removes the need to ever write the argument.** It only supplies a fallback. You still write `Container<number>` whenever you want something other than the default.
- **Putting a defaulted parameter before a required one.** `<T = string, U>` is TS2706. Put required parameters first and defaulted ones last.
- **Expecting the default to beat inference.** A default fills a type parameter only when nothing else does. `wrap(1)` on `function wrap<T = string>(value: T): T[]` infers `number`.
- **Defaulting to `any`.** `<T = any>` switches off checking wherever the default applies. Default to a real type such as `string`, or to `unknown`.
- **Confusing a default with a constraint.** `<T = string>` sets a fallback and does not restrict what `T` can be. Restricting `T` is the job of `extends`, which [[generic-constraints-and-defaults]] covers.
```

## Practice

```task
id: dtp-default-used
title: A function with a defaulted type parameter
goal: |
  Work in `~/lab/generics`. Write `makebag.ts` with `function makeBag<T = string>(): T[]` returning `[]`. Call it once with no type argument, as `const bag = makeBag()`, push `"hello"` and print it. Then call `makeBag<number>()`, push `1` and print that:

  ```
  [ 'hello' ]
  [ 1 ]
  ```

  Then emit a declaration file and confirm that `bag` is `string[]`, filled in from the default, and that the number call is `number[]`.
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
  Still in `~/lab/generics`, write `shelf.ts` with an interface `Shelf<T = string, U>` that has `item: T` and `owner: U`. The compiler should reject it, because a required type parameter, `U`, follows a defaulted one, `T`.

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
