---
id: constraints-with-defaults
title: "Constraints with defaults"
summary: "A type parameter can have both a constraint and a default, as in `T extends object = Record<string, unknown>`. The constraint limits what `T` can be, and the default is what `T` becomes when a use leaves the argument out. Two rules govern the pair. The default must satisfy the constraint, or the declaration fails with `TS2344`, and a parameter with a default may not be followed by one without, or it fails with `TS2706`. This lesson adds a default to a constrained parameter, reads how it fills in when the argument is left out and triggers both errors on purpose."
minutes: 24
objectives:
  - "Give a type parameter a default with `T = Default`"
  - "Combine a default with a constraint, `T extends C = D`"
  - "Explain why a default that breaks the constraint is `TS2344`"
  - "Order type parameters so a required one never follows a defaulted one, which is `TS2706`"
  - "Read how a left-out type argument falls back to the default"
sources:
  - title: "TypeScript 2.3 release notes: Generic parameter defaults"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-3.html#generic-parameter-defaults
  - title: "TypeScript Handbook: Generic constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
resources:
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
    kind: docs
    note: "The generics chapter. A default goes in the same `<...>` list as a constraint, written `= Default` after the parameter."
  - title: "TypeScript 2.3 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-2-3.html
    kind: reference
    note: "Where generic parameter defaults were introduced, with the two rules this lesson demonstrates: a default must satisfy its constraint, and a required parameter may not follow a defaulted one."
---

## A default fills in an omitted type argument

[[generics]] introduced defaults on their own, and here a default sits next to a constraint. The constraint says what `T` must be, and the default says what `T` is when a use does not say. You write the default with `=` after the parameter name, and after the constraint when there is one. A common case is a container that usually holds a plain object but sometimes holds something more specific:

```console runnable
$ mkdir -p ~/lab/generic-constraints-and-defaults/defaults
$ cd ~/lab/generic-constraints-and-defaults/defaults
$ cat > api.ts <<'EOF'
interface ApiResult<T extends object = Record<string, unknown>> {
  ok: boolean
  data: T
}
type Default = ApiResult
type User = ApiResult<{ id: number }>
EOF
$ tsc --declaration --emitDeclarationOnly api.ts
$ cat api.d.ts
interface ApiResult<T extends object = Record<string, unknown>> {
    ok: boolean;
    data: T;
}
type Default = ApiResult;
type User = ApiResult<{
    id: number;
}>;
```

The parameter list is `T extends object = Record<string, unknown>`. The `extends object` part is the constraint, so `T` must be an object type. The `= Record<string, unknown>` part is the default, so a use that writes `ApiResult` with no type argument gets `Record<string, unknown>` for `T`. `Default` is therefore a complete type even though it names no argument, and `User` supplies `{ id: number }`, which overrides the default. The declaration file keeps `ApiResult` as written, and the default still applies there. A default makes the type argument optional, so a simple use stays short and an exact type is still available when you need one.

```quiz
id: gc-default-role
question: "What does the `= Record<string, unknown>` add in `interface ApiResult<T extends object = Record<string, unknown>>`?"
options:
  - text: "A default, so `ApiResult` written with no type argument uses `Record<string, unknown>` for `T`"
    correct: true
  - "A second constraint that `T` must also match"
  - "A runtime value assigned to `data`"
  - "The type `T` becomes at every use, even when an argument is passed"
explain: "`= Record<string, unknown>` makes the type argument optional by supplying a fallback. The constraint `extends object` still limits what an explicit argument may be, and the default applies only when none is given."
```

## The default must satisfy the constraint

The compiler uses a default as `T`, so the default has to obey the same constraint as every explicit argument. Give a default that breaks the constraint and the compiler rejects the declaration itself, not a later use, with `TS2344`:

```console runnable
$ cat > baddefault.ts <<'EOF'
interface Box<T extends { length: number } = number> {
  value: T
}
EOF
$ tsc --noEmit baddefault.ts
baddefault.ts(1,46): error TS2344: Type 'number' does not satisfy the constraint '{ length: number; }'.
```

`T extends { length: number }` requires every `T` to have a `length`, and `number` has none. `TS2344` is reported at the default, the same "does not satisfy the constraint" error that a bad explicit type argument gets, because a default is the type argument when none is given. The fix is a default that satisfies the constraint, such as `= string` or `= number[]`.

## A required parameter may not follow a defaulted one

The second rule is about order, and it is the same rule [[generics]] showed for defaults on their own. Once a parameter has a default, every parameter after it needs one too, as with optional function parameters. A required parameter after a defaulted one is `TS2706`:

```console runnable
$ cat > order.ts <<'EOF'
interface Pair<A = string, B> {
  first: A
  second: B
}
EOF
$ tsc --noEmit order.ts
order.ts(1,28): error TS2706: Required type parameters may not follow optional type parameters.
```

`A` has a default, `B` does not, and `B` comes after `A`, so the compiler reports `TS2706`. Type arguments are written left to right, so a use that sets `B` must also write `A`, and the default for `A` could never apply. The compiler rejects that order instead of allowing a default that can never be used. The fix is to put defaults last, as in `interface Pair<B, A = string>`, or to give `B` a default too. Once one type parameter has a default, every parameter after it is optional as well.

```quiz
id: gc-ts2706
question: "Why is `interface Pair<A = string, B>` an error (`TS2706`)?"
options:
  - text: "A required parameter, `B`, follows a defaulted one, `A`, and every parameter after a default needs a default too"
    correct: true
  - "A default is allowed only on the last type parameter"
  - "A default cannot be a primitive type such as `string`"
  - "An interface type parameter cannot have a default, only a function's can"
explain: "Type arguments are written left to right, so setting `B` would always mean writing `A` too, and the default for `A` could never be used. Defaults must come last, as optional function parameters do."
```

```mistakes
- **A default that breaks its own constraint.** `T extends { length: number } = number` is `TS2344` at the declaration. The default must satisfy the constraint, so pick one that does, such as `string`.
- **Putting a required parameter after a defaulted one.** `<A = string, B>` is `TS2706`. Reorder so defaults are last, or give every later parameter a default.
- **Assuming a default is also a constraint.** `<T = string>` still accepts `number` as the argument, and the default applies only when the argument is left out. Add `extends` if you also want to limit `T`.
- **Writing the default before the constraint.** The order is the name, then `extends C`, then `= D`, as in `<T extends object = Record<string, unknown>>`. Swapped, `<T = Record<string, unknown> extends object>` fails with `TS1005: '?' expected`, because the parser reads `Record<string, unknown> extends object` as the start of a conditional type.
```

## Practice

```task
id: gc-add-default
title: Give a constrained parameter a default
goal: |
  Work in `~/lab/generic-constraints-and-defaults/defaults`. Write `env.ts` with an interface `Config<T extends object = Record<string, string>>` that has a field `values: T`. Then declare two type aliases and no runtime code, `type Plain = Config`, which uses the default, and `type Ports = Config<{ http: number }>`, which overrides it. Emit a declaration file and confirm that the constraint and the default appear in the emitted signature.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/defaults
hints:
  - 'The parameter is `T extends object = Record<string, string>`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly env.ts`.'
  - 'The `.d.ts` should contain `= Record<string, string>` in the signature.'
checks:
  - name: The declaration records the constraint and default
    run: cd /home/learner/lab/generic-constraints-and-defaults/defaults && tsc --declaration --emitDeclarationOnly env.ts && grep -q 'extends object' env.d.ts && grep -q 'Record<string, string>' env.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/defaults
  cat > env.ts <<'EOF'
  interface Config<T extends object = Record<string, string>> {
    values: T
  }
  type Plain = Config
  type Ports = Config<{ http: number }>
  EOF
  tsc --declaration --emitDeclarationOnly env.ts
  cat env.d.ts
```

```task
id: gc-ordering-error
title: Trigger the ordering error
goal: |
  Still in `~/lab/generic-constraints-and-defaults/defaults`, write `ord.ts` with an interface `Row<A = string, B>`, a defaulted parameter followed by a required one. Confirm the compiler rejects it with `TS2706`.

  Run `tsc --noEmit ord.ts` and read the error.
setup: |
  mkdir -p /home/learner/lab/generic-constraints-and-defaults/defaults
hints:
  - 'Put the default on the first parameter and leave the second required.'
  - 'The error is `TS2706`, about required parameters following optional ones.'
  - '`tsc` prints its errors on standard output, so `tsc --noEmit ord.ts | grep TS2706` finds the line.'
checks:
  - name: The bad ordering is rejected with TS2706
    run: cd /home/learner/lab/generic-constraints-and-defaults/defaults && tsc --noEmit ord.ts 2>&1 | grep -q 'TS2706' && echo ok
    expect: ok
solution: |
  cd ~/lab/generic-constraints-and-defaults/defaults
  cat > ord.ts <<'EOF'
  interface Row<A = string, B> {
    a: A
    b: B
  }
  EOF
  tsc --noEmit ord.ts
```
