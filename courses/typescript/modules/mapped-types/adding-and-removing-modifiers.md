---
id: adding-and-removing-modifiers
title: "Adding and removing modifiers"
summary: "While a mapped type loops over keys it can also change each member's modifiers — the `readonly` that makes a member immutable and the `?` that makes it optional. Write `readonly` or `?` in the map to add them to every member, and write `-readonly` or `-?` to strip them away. This is how `Readonly<T>` locks a type and how `Required<T>` forces every optional member to be present. This lesson adds both modifiers, removes both with the `-` form, and proves the result with a compiler error and a run of `Object.freeze`, whose return type is a `Readonly` mapped type from the standard library."
minutes: 24
objectives:
  - "Add `readonly` to every member in a mapped type"
  - "Add `?` to make every member optional"
  - "Strip a modifier with the `-readonly` and `-?` forms"
  - "Know that a bare `readonly`/`?` means `+`, which is the default"
  - "Connect `Object.freeze` to the `Readonly` mapped type"
sources:
  - title: "TypeScript Handbook: Mapping Modifiers"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html#mapping-modifiers
  - title: "TypeScript Handbook: readonly Properties"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#readonly-properties
  - title: "MDN: Object.freeze"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object/freeze
resources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
    kind: docs
    note: "`Readonly<T>`, `Partial<T>` and `Required<T>` are exactly the four modifier moves in this lesson. Read their one-line definitions and you will recognize `readonly`, `?`, and `-?`."
  - title: "TypeScript Handbook: Optional Properties"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#optional-properties
    kind: reference
    note: "The `?` modifier and what an optional member means — the value may be present or `undefined`. The map adds or removes exactly this marker."
---

## Two modifiers to add

Every member of an object type carries two optional markers: `readonly`, which forbids reassignment, and `?`, which makes the member optional. A mapped type can set both while it loops. Write the marker before the `[K in ...]` for `readonly`, and after the `]` for `?`:

```console runnable
$ mkdir -p ~/lab/mapped-types

$ cd ~/lab/mapped-types

$ cat > addmod.ts <<'EOF'
type User = { id: number; name: string }
type ReadonlyUser = { readonly [K in keyof User]: User[K] }
type PartialUser = { [K in keyof User]?: User[K] }
EOF

$ tsc --declaration --emitDeclarationOnly addmod.ts

$ cat addmod.d.ts
type User = {
    id: number;
    name: string;
};
type ReadonlyUser = {
    readonly [K in keyof User]: User[K];
};
type PartialUser = {
    [K in keyof User]?: User[K];
};
```

`ReadonlyUser` adds `readonly` to every member; `PartialUser` adds `?` to every member. These two maps are the whole of the standard library's `Readonly<T>` and `Partial<T>` — nothing more than a loop that sets one marker.

```quiz
id: mt-mod-positions
question: "In a mapped type, where do `readonly` and `?` go?"
options:
  - text: "`readonly` before `[K in ...]`, `?` after the `]`"
    correct: true
  - "Both before `[K in ...]`"
  - "Both after the `]`"
  - "`readonly` after the `]`, `?` before `[K in ...]`"
explain: "A mapped type writes `readonly` in front of the key bracket and `?` after it: `{ readonly [K in keyof T]?: T[K] }` makes every member both readonly and optional."
```

## Removing a modifier with the minus form

A mapped type is the only place you can *remove* a modifier that the source already has. Prefix the marker with `-`: `-readonly` strips immutability, and `-?` makes an optional member required. This is how `Required<T>` is built. Start from a type whose members are already `readonly` and optional, and take both away:

```console runnable
$ cat > stripmod.ts <<'EOF'
type Locked = { readonly id: number; readonly name?: string }
type Unlocked = { -readonly [K in keyof Locked]-?: Locked[K] }
EOF

$ tsc --declaration --emitDeclarationOnly stripmod.ts

$ cat stripmod.d.ts
type Locked = {
    readonly id: number;
    readonly name?: string;
};
type Unlocked = {
    -readonly [K in keyof Locked]-?: Locked[K];
};
```

`Unlocked` walks `Locked` and removes both markers: every member is now writable and required. The bare `readonly` and `?` you wrote in the first example are really `+readonly` and `+?` — the `+` is the default and almost always left off. You only ever write the `+` to pair it visibly with a `-` elsewhere; in practice you see `readonly`, `?`, `-readonly`, and `-?`.

## Proving the modifiers took effect

A declaration file shows the syntax; a compile error shows the behavior. The `readonly` map really forbids assignment:

```console runnable
$ cat > locked.ts <<'EOF'
type User = { id: number; name: string }
type ReadonlyUser = { readonly [K in keyof User]: User[K] }
const u: ReadonlyUser = { id: 1, name: "Ada" }
u.id = 2
EOF

$ tsc --noEmit locked.ts
locked.ts(4,3): error TS2540: Cannot assign to 'id' because it is a read-only property.
```

And the `-?` map really makes an optional member required — leave it out and the compiler objects:

```console runnable
$ cat > required.ts <<'EOF'
type Locked = { readonly id: number; readonly name?: string }
type Unlocked = { -readonly [K in keyof Locked]-?: Locked[K] }
const x: Unlocked = { id: 1 }
EOF

$ tsc --noEmit required.ts
required.ts(3,7): error TS2741: Property 'name' is missing in type '{ id: number; }' but required in type 'Unlocked'.
```

`name` was optional on `Locked`, but `Unlocked` stripped the `?`, so the compiler now demands it. The two `-` forms are the only way to reach back and clear a modifier the source type set.

## Readonly in the standard library, at runtime

You meet a `Readonly` mapped type the moment you call `Object.freeze`. The library types `Object.freeze(x)` as `Readonly<typeof x>`, so the compiler knows the result is immutable — and the object really is frozen at runtime:

```console runnable
$ cat > freeze.ts <<'EOF'
const config = { host: "localhost", port: 8080 }
const frozen = Object.freeze(config)
console.log(frozen.host)
console.log(Object.isFrozen(frozen))
EOF

$ tsc --declaration --emitDeclarationOnly freeze.ts

$ cat freeze.d.ts
declare const config: {
    host: string;
    port: number;
};
declare const frozen: Readonly<{
    host: string;
    port: number;
}>;
```

```console runnable
$ node freeze.ts
localhost
true
```

The declaration shows `frozen` typed `Readonly<{ host: string; port: number }>` — the mapped type applied for you — and the run confirms the object is genuinely frozen. Type and runtime agree: `Object.freeze` is where the `Readonly` map and real immutability meet.

```mistakes
- **Putting `?` before the key bracket.** The optional marker goes *after* the `]`: `{ [K in keyof T]?: T[K] }`. Only `readonly` goes in front.
- **Expecting `-readonly` to work on a normal object type.** The `-` forms are a mapped-type feature. You cannot write `-readonly` on a plain property; it only removes a modifier while mapping.
- **Thinking `readonly` is deep.** A `readonly` mapped type locks the top-level members only. A nested object is still mutable through them; deep immutability needs a recursive mapped type.
- **Forgetting the `+` is implied.** A bare `readonly` or `?` is `+readonly`/`+?`. Writing `+` is legal but redundant; reserve your attention for the `-` forms, which actually change something.
```

## Practice

```task
id: mt-mod-make-optional
title: Make every member optional
goal: |
  Work in `~/lab/mapped-types`. Write `optional.ts` with a mapped type `AllOptional<T> = { [K in keyof T]?: T[K] }`, apply it to `type Settings = { theme: string; fontSize: number }`, and build a `const partial: AllOptional<Settings> = {}` — an empty object, legal because every member is now optional. Print `partial.theme ?? "default"`.

  It must type-check cleanly under strict, and running it must print exactly:

  ```
  default
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'The `?` goes after the key bracket: `{ [K in keyof T]?: T[K] }`.'
  - 'An empty object `{}` satisfies a fully optional type.'
  - '`partial.theme` is `string | undefined`, so `?? "default"` supplies a fallback.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/mapped-types && tsc --noEmit --strict optional.ts && echo clean
    expect: clean
  - name: It adds the optional modifier in a mapped type
    run: cd /home/learner/lab/mapped-types && grep -Eq 'in keyof' optional.ts && echo ok
    expect: ok
  - name: Running it prints the fallback
    run: cd /home/learner/lab/mapped-types && node optional.ts
    expect: default
solution: |
  cd ~/lab/mapped-types
  cat > optional.ts <<'EOF'
  type AllOptional<T> = { [K in keyof T]?: T[K] }
  type Settings = { theme: string; fontSize: number }
  const partial: AllOptional<Settings> = {}
  console.log(partial.theme ?? "default")
  EOF
  tsc --noEmit --strict optional.ts
  node optional.ts
```

```task
id: mt-mod-strip-readonly
title: Strip readonly away
goal: |
  Still in `~/lab/mapped-types`, write `unlock.ts` with a mapped type `Mutable<T> = { -readonly [K in keyof T]: T[K] }`, a `type Frozen = { readonly count: number }`, and a value `const m: Mutable<Frozen> = { count: 0 }` that you then reassign with `m.count = 5`. Print `m.count`.

  It must type-check cleanly under strict (the `-readonly` makes the reassignment legal), and running it must print exactly:

  ```
  5
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'The `-readonly` prefix removes the modifier the source set.'
  - 'Without `Mutable`, `m.count = 5` would be a `readonly` error.'
  - 'Assign, then `console.log(m.count)`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/mapped-types && tsc --noEmit --strict unlock.ts && echo clean
    expect: clean
  - name: It strips readonly with the minus form
    run: cd /home/learner/lab/mapped-types && grep -q '\-readonly' unlock.ts && echo ok
    expect: ok
  - name: Running it prints the reassigned value
    run: cd /home/learner/lab/mapped-types && node unlock.ts
    expect: '5'
solution: |
  cd ~/lab/mapped-types
  cat > unlock.ts <<'EOF'
  type Mutable<T> = { -readonly [K in keyof T]: T[K] }
  type Frozen = { readonly count: number }
  const m: Mutable<Frozen> = { count: 0 }
  m.count = 5
  console.log(m.count)
  EOF
  tsc --noEmit --strict unlock.ts
  node unlock.ts
```
