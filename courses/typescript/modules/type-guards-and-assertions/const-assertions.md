---
id: const-assertions
title: "const assertions"
summary: "A const assertion, `as const`, tells the compiler to infer the narrowest possible type for a literal: literal values stay literal instead of widening, and objects and arrays become deeply `readonly`. This lesson reads the frozen types in a declaration file, turns a frozen array into a union of its members with `typeof arr[number]`, watches the compiler reject a mutation of a readonly tuple, contrasts the result with ordinary widening, and makes the case that `as const` is the one assertion that can never lie."
minutes: 25
objectives:
  - "Freeze a literal into its narrowest type with `as const`"
  - "Read the `readonly` tuple and deeply-readonly object a const assertion produces"
  - "Derive a union of a frozen array's members with `typeof arr[number]`"
  - "See the compiler reject a mutation of a readonly tuple"
  - "Explain why `as const` cannot produce a runtime error the way other assertions can"
sources:
  - title: "TypeScript 3.4 release notes: const assertions"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html#const-assertions
  - title: "TypeScript Handbook: Literal inference"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html#literal-inference
  - title: "MDN: Object.freeze"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/freeze
resources:
  - title: "TypeScript 3.4 release notes"
    url: https://www.typescriptlang.org/docs/handbook/release-notes/typescript-3-4.html
    kind: reference
    note: "Where `as const` was introduced, with the three rules: no literal widening, array literals become readonly tuples, object literals become readonly. The reference for this lesson."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "Background on how the compiler normally widens a literal to its primitive type — the behaviour `as const` switches off."
---

## Freezing a literal

You met `as const` briefly in [[variables-and-operators]] as the one safe assertion. Here is the full rule. Normally the compiler **widens** a literal: a `const` array of strings becomes `string[]`, an object's fields become their primitive types. A const assertion switches that off and infers the narrowest type instead — literal values stay literal, and arrays and objects become deeply `readonly`.

See it on an array. Emit a declaration file and read what the compiler inferred:

```console runnable
$ mkdir -p ~/lab/type-guards-and-assertions/const-assertions

$ cd ~/lab/type-guards-and-assertions/const-assertions

$ cat > roles.ts <<'EOF'
const roles = ["admin", "editor", "viewer"] as const
EOF

$ tsc --declaration --emitDeclarationOnly roles.ts

$ cat roles.d.ts
declare const roles: readonly ["admin", "editor", "viewer"];
```

Without `as const` this would be `string[]`. With it, `roles` is a **readonly tuple**: a fixed-length sequence whose every slot is a literal type — position 0 is exactly `"admin"`, not `string`. The compiler now knows the length, the order, and the exact value at each index.

## From frozen array to union

That tuple is a single source of truth. Index it with `[number]` and you get a union of every member's type — one array that drives both the runtime list and the type:

```console runnable
$ cat > union.ts <<'EOF'
const roles = ["admin", "editor", "viewer"] as const
type Role = typeof roles[number]
export { roles }
export type { Role }
EOF

$ tsc --declaration --emitDeclarationOnly union.ts

$ cat union.d.ts
declare const roles: readonly ["admin", "editor", "viewer"];
type Role = typeof roles[number];
```

`typeof roles` is the tuple type; indexing it by `number` asks "what is the type of any numeric index?", which is the union `"admin" | "editor" | "viewer"`. Add a role to the array and the `Role` type grows with it — you never maintain the list twice. This pattern recurs throughout the [[enums-and-const]] and [[unions-and-literals]] modules; `as const` is what makes it possible.

```quiz
id: ca-union-from-array
question: "`const roles = [\"a\", \"b\"] as const`. What is `typeof roles[number]`?"
options:
  - text: "`\"a\" | \"b\"` — the union of the tuple's member types"
    correct: true
  - "`string` — the element type widens"
  - "`readonly [\"a\", \"b\"]` — the whole tuple"
  - "`number` — the index type"
explain: "Indexing a tuple type by `number` yields the union of all its element types. Because `as const` kept them as literals, the result is the precise union `\"a\" | \"b\"`, not `string`."
```

## readonly means readonly

The `readonly` is enforced. A frozen tuple has no mutating methods — the compiler removes `push`, `pop`, and index assignment:

```console runnable
$ cat > mutate.ts <<'EOF'
const roles = ["admin", "editor", "viewer"] as const
roles.push("owner")
EOF

$ tsc --noEmit --strict mutate.ts
mutate.ts(2,7): error TS2339: Property 'push' does not exist on type 'readonly ["admin", "editor", "viewer"]'.
```

`TS2339` — `push` is simply not part of a readonly tuple's type. This is a compile-time guarantee only (the `as const` is erased, so nothing stops a cast-away mutation at runtime), but within type-checked code the frozen value cannot be changed, which is exactly what you want for a constant lookup.

## Objects freeze deeply

The same applies to objects, and it goes all the way down — nested objects and arrays are frozen too:

```console runnable
$ cat > config.ts <<'EOF'
const config = { env: "prod", retries: 3 } as const
EOF

$ tsc --declaration --emitDeclarationOnly config.ts

$ cat config.d.ts
declare const config: {
    readonly env: "prod";
    readonly retries: 3;
};
```

Every property is `readonly`, and each value is its literal type — `env` is `"prod"`, `retries` is `3`, not `string` and `number`. Compare that to the same object without the assertion:

```console runnable
$ cat > wide.ts <<'EOF'
const roles = ["admin", "editor", "viewer"]
const config = { env: "prod", retries: 3 }
EOF

$ tsc --declaration --emitDeclarationOnly wide.ts

$ cat wide.d.ts
declare const roles: string[];
declare const config: {
    env: string;
    retries: number;
};
```

A mutable `string[]`, and an object of `string`/`number` with writable fields. That is the default the const assertion overrides. The narrow types unlock real checking — a function that takes a `Role` will accept `roles[0]` but reject an arbitrary `string`:

```console runnable
$ cat > check.ts <<'EOF'
const roles = ["admin", "editor", "viewer"] as const
type Role = typeof roles[number]
function setRole(r: Role): void {}
setRole("admin")
const s: string = "admin"
setRole(s)
EOF

$ tsc --noEmit --strict check.ts
check.ts(6,9): error TS2345: Argument of type 'string' is not assignable to parameter of type '"admin" | "editor" | "viewer"'.
```

`setRole("admin")` passes — the literal is a valid `Role`. `setRole(s)` fails with `TS2345`, because a general `string` might be anything. The frozen array gave you a type that catches a typo at compile time.

## The assertion that cannot lie

`as const` is a type assertion, but it is unlike `as number` or `!` in the way that matters: it only ever makes a type **more specific**, never claims a value is something it is not. Narrowing `"prod"` from `string` to `"prod"` is always true — the value really is `"prod"`. So there is no false promise to break, and no runtime crash it can cause. That is why it is the one assertion you can reach for freely, where `as` and `!` are tools of last resort.

```quiz
id: ca-cannot-lie
question: "Why can `as const` not cause a runtime error the way `value as number` can?"
options:
  - text: "It only narrows a value to a more specific version of what it already is, so the claim is always true"
    correct: true
  - "It inserts a runtime check that throws on mismatch"
  - "It calls `Object.freeze` to prevent all errors"
  - "It cannot be used on values, only types"
explain: "Other assertions can claim a value is a type it is not, which surfaces as a runtime crash. `as const` only makes a literal's type narrower than the widened default — a claim that is always accurate — so there is nothing to break."
```

```mistakes
- **Expecting `as const` to freeze the value at runtime.** It is erased; it is a compile-time `readonly`, not `Object.freeze`. Cast-away code can still mutate. Combine with `Object.freeze` if you need both.
- **Writing `as const` where you need a mutable value.** The result is `readonly`; you cannot `push` or reassign members. Use it only for constants.
- **Forgetting `[number]` when deriving the union.** `typeof roles` is the tuple; `typeof roles[number]` is the union of its members. The first alone is not the union.
- **Annotating the variable and losing the narrow type.** `const roles: string[] = [...] as const` throws the literals away again. Let the const assertion drive the type; do not widen it back with an annotation.
```

## Practice

```task
id: ca-freeze-array
title: Freeze a role list and derive its union
goal: |
  Work in `~/lab/type-guards-and-assertions/const-assertions`. Write `roles.ts` that declares `const ROLES = ["admin", "editor", "viewer"] as const`, a type `Role = typeof ROLES[number]`, and a `const first: Role = ROLES[0]`. Print `first`.

  Confirm the output runs and that the emitted declaration shows a `readonly` tuple, not `string[]`.

  The output of running the file must be exactly:

  ```
  admin
  ```
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/const-assertions
hints:
  - 'Add `as const` to the array literal.'
  - 'Derive the union with `type Role = typeof ROLES[number]`.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly roles.ts` and read `roles.d.ts`.'
checks:
  - name: The file runs and prints the first role
    run: cd /home/learner/lab/type-guards-and-assertions/const-assertions && node roles.ts
    expect: admin
  - name: The declaration shows a readonly tuple, not a mutable array
    run: cd /home/learner/lab/type-guards-and-assertions/const-assertions && tsc --declaration --emitDeclarationOnly roles.ts && grep -q 'readonly \["admin"' roles.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/const-assertions
  cat > roles.ts <<'EOF'
  const ROLES = ["admin", "editor", "viewer"] as const
  type Role = typeof ROLES[number]
  const first: Role = ROLES[0]
  console.log(first)
  EOF
  node roles.ts
  tsc --declaration --emitDeclarationOnly roles.ts
  cat roles.d.ts
```

```task
id: ca-freeze-object
title: Freeze a config object deeply
goal: |
  Still in `~/lab/type-guards-and-assertions/const-assertions`, write `conf.ts` with a single `const CONFIG = { env: "prod", retries: 3 } as const`. Emit a declaration file and confirm each property is `readonly` with its literal type — `env` typed `"prod"`, not `string`.
setup: |
  mkdir -p /home/learner/lab/type-guards-and-assertions/const-assertions
hints:
  - 'Add `as const` to the object literal.'
  - 'Emit with `tsc --declaration --emitDeclarationOnly conf.ts`.'
  - 'The declaration should show `readonly env: "prod"`.'
checks:
  - name: The declaration shows a readonly literal property, not a widened string
    run: cd /home/learner/lab/type-guards-and-assertions/const-assertions && tsc --declaration --emitDeclarationOnly conf.ts && grep -qE 'readonly env.*prod' conf.d.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/type-guards-and-assertions/const-assertions
  cat > conf.ts <<'EOF'
  const CONFIG = { env: "prod", retries: 3 } as const
  EOF
  tsc --declaration --emitDeclarationOnly conf.ts
  cat conf.d.ts
```
