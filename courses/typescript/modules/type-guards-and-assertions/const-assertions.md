---
id: const-assertions
title: "const assertions"
summary: "A const assertion, `as const`, tells the compiler to infer the narrowest possible type for a literal. Literal values stay literal instead of widening, and objects and arrays become deeply `readonly`. This lesson reads the frozen types in a declaration file, turns a frozen array into a union of its members with `typeof arr[number]` and watches the compiler reject a mutation of a readonly tuple. It then compares the result with ordinary widening and shows why `as const` is the one assertion that cannot lie."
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
    note: "The release that introduced `as const`, with its three rules. Literal types are not widened, array literals become readonly tuples, and object literals get readonly properties."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "Background on how the compiler normally widens a literal to its primitive type, the behaviour `as const` switches off."
---

## Freezing a literal

You met `as const` briefly in [[variables-and-operators]] as the one safe assertion. This lesson gives the full rule. Normally the compiler widens a literal, so a `const` array of strings becomes `string[]` and an object's fields get their primitive types. A const assertion switches that off and infers the narrowest type instead. Literal values stay literal, and arrays and objects become deeply `readonly`.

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

Without `as const` this would be `string[]`. With it, `roles` is a readonly tuple, a fixed-length sequence where every slot has a literal type. Position 0 is `"admin"` rather than `string`. The compiler now knows the length, the order and the exact value at each index.

## From frozen array to union

That tuple can drive a type as well as the runtime list. Index the tuple's type with `[number]` and you get the union of its member types, so one array gives you both:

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
export { roles };
export type { Role };
```

`typeof roles` is the tuple type. Indexing it by `number` asks for the type at any numeric index, which is the union `"admin" | "editor" | "viewer"`. The `export` lines make `union.ts` a module, so the declaration file ends with the same exports. Add a role to the array and the `Role` type grows with it, so you never maintain the list twice. [[enums-and-const]] uses this pattern again, and `as const` is what makes it possible.

```quiz
id: ca-union-from-array
question: "`const roles = [\"a\", \"b\"] as const`. What is `typeof roles[number]`?"
options:
  - text: "`\"a\" | \"b\"`, because indexing the tuple by `number` gives the union of its member types"
    correct: true
  - "`string`, because indexing an array always gives its widened element type"
  - "`readonly [\"a\", \"b\"]`, because `[number]` returns the whole tuple type"
  - "`number`, because `[number]` asks for the index type"
explain: "Indexing a tuple type by `number` gives the union of all its element types. Because `as const` kept them as literals, the result is the precise union `\"a\" | \"b\"`, not `string`."
```

## The compiler enforces readonly

A frozen tuple has no mutating methods. Its type leaves out `push` and `pop`, and every index is read-only:

```console runnable
$ cat > mutate.ts <<'EOF'
const roles = ["admin", "editor", "viewer"] as const
roles.push("owner")
roles[0] = "owner"
EOF

$ tsc --noEmit --strict mutate.ts
mutate.ts(2,7): error TS2339: Property 'push' does not exist on type 'readonly ["admin", "editor", "viewer"]'.
mutate.ts(3,7): error TS2540: Cannot assign to '0' because it is a read-only property.
```

`TS2339` says `push` is not part of a readonly tuple's type, and assigning to an index fails with `TS2540`. The guarantee exists only at compile time. The `as const` is erased, so code that casts the type away can still mutate the array at runtime. Within type-checked code the frozen value cannot change, which is what you want for a constant lookup.

## Objects freeze deeply

The same applies to objects, all the way down. A nested array or object inside the literal is frozen too:

```console runnable
$ cat > config.ts <<'EOF'
const config = { env: "prod", retries: 3, regions: ["eu", "us"] } as const
EOF

$ tsc --declaration --emitDeclarationOnly config.ts

$ cat config.d.ts
declare const config: {
    readonly env: "prod";
    readonly retries: 3;
    readonly regions: readonly ["eu", "us"];
};
```

Every property is `readonly` and has its literal type, so `env` is `"prod"` and `retries` is `3` rather than `string` and `number`. The nested array became a readonly tuple too. Compare that with the same object without the assertion:

```console runnable
$ cat > wide.ts <<'EOF'
const roles = ["admin", "editor", "viewer"]
const config = { env: "prod", retries: 3, regions: ["eu", "us"] }
EOF

$ tsc --declaration --emitDeclarationOnly wide.ts

$ cat wide.d.ts
declare const roles: string[];
declare const config: {
    env: string;
    retries: number;
    regions: string[];
};
```

Without the assertion, `roles` is a mutable `string[]`, and `config` has writable `string`, `number` and `string[]` fields. That is the default the const assertion overrides. The narrow types allow stricter checks. A function that takes a `Role` accepts the literal `"admin"` but rejects an arbitrary `string`:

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

`setRole("admin")` passes, because the literal is a valid `Role`. `setRole(s)` fails with `TS2345`, because a general `string` might hold anything. The frozen array gave you a type that catches a misspelled role at compile time.

## The assertion that cannot lie

`as const` is a type assertion, but it differs from `as number` or `!` in one important way. It only makes a type more specific, and it never claims a value is something it is not. Typing `"prod"` as `"prod"` instead of `string` is always true, because the value is `"prod"`. So there is no false promise to break and no runtime crash it can cause. That is why you can use it freely, while `as` and `!` are tools of last resort.

```quiz
id: ca-cannot-lie
question: "Why can `as const` not cause a runtime error the way `value as number` can?"
options:
  - text: "Because it only narrows a value's type to a more specific version of what it already is, so the claim is always true"
    correct: true
  - "Because it inserts a runtime check that throws on a mismatch"
  - "Because it calls `Object.freeze`, which prevents all errors"
  - "Because it applies only to types and never to values"
explain: "Other assertions can claim a value has a type it does not have, and that surfaces as a runtime crash. `as const` only makes a literal's type narrower than the widened default. That claim is always accurate, so there is nothing to break."
```

```mistakes
- **Expecting `as const` to freeze the value at runtime.** It is erased, so it gives a compile-time `readonly` and does not call `Object.freeze`. Code that casts the type away can still mutate the value. Combine it with `Object.freeze` if you need both.
- **Writing `as const` where you need a mutable value.** The result is `readonly`, so you cannot `push` or reassign members. Use it only for constants.
- **Forgetting `[number]` when deriving the union.** `typeof roles` is the tuple, and `typeof roles[number]` is the union of its members.
- **Annotating the variable and losing the narrow type.** `const roles: string[] = [...] as const` compiles, but `roles` is then a plain `string[]` and the literals are gone. Let the const assertion drive the type, and do not widen it back with an annotation.
```

## Practice

```task
id: ca-freeze-array
title: Freeze a role list and derive its union
goal: |
  Work in `~/lab/type-guards-and-assertions/const-assertions`. Write `roles.ts` that declares `const ROLES = ["admin", "editor", "viewer"] as const`, a type `Role = typeof ROLES[number]` and a `const first: Role = ROLES[0]`. Print `first`.

  Run it, then emit a declaration file and confirm it shows a `readonly` tuple rather than `string[]`.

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
  Still in `~/lab/type-guards-and-assertions/const-assertions`, write `conf.ts` with a single `const CONFIG = { env: "prod", retries: 3 } as const`. Emit a declaration file and confirm that each property is `readonly` and has its literal type, so `env` is typed `"prod"` rather than `string`.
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
