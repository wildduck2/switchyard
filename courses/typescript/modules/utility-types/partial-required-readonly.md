---
id: partial-required-readonly
title: "Partial, Required and Readonly"
summary: "The three modifier utilities each rewrite the `?` and `readonly` flags on every member of an object type without you touching the type itself. `Partial<T>` makes every member optional, the shape an update or patch function wants; `Required<T>` strips the `?` back off, the shape a config object has after defaults are filled in; and `Readonly<T>` marks every member read-only, so a reassignment is a compile error. This lesson uses each one in the situation it was built for, reads them back in a declaration file, and watches the compiler reject an empty `Required` object and a write to a `Readonly` field."
minutes: 24
objectives:
  - "Make every member optional with `Partial<T>` for a patch or update"
  - "Strip the optional modifier with `Required<T>`"
  - "Freeze a type against reassignment with `Readonly<T>`"
  - "Read how the three utilities appear in an emitted declaration"
  - "Recognise the errors each one produces: `TS2741` and `TS2540`"
sources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
resources:
  - title: "MDN: Object spread"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Spread_syntax
    kind: docs
    note: "A `Partial<T>` patch is usually merged with a spread, `{ ...base, ...patch }`. This is the runtime side of the update pattern the first section builds."
  - title: "TypeScript source: lib.es5.d.ts"
    url: https://github.com/microsoft/TypeScript/blob/main/src/lib/es5.d.ts
    kind: reference
    note: "The one-line definitions of `Partial`, `Required` and `Readonly` as mapped types. The module [[mapped-types]] rebuilt them; here you use them."
---

## Three utilities that rewrite modifiers

A utility type is a generic type the standard library ships for you, ready to use with no import. The first three are the modifier utilities, and they do one job each: take an object type and flip the optional (`?`) or read-only flag on every member. `Partial<T>` adds `?`, `Required<T>` removes it, and `Readonly<T>` adds `readonly`. The module [[mapped-types]] showed these are each a one-line mapped type; this module is about reaching for them fluently.

Start with `Partial<T>`. It makes every member optional, which is exactly the shape a patch or update function wants — a caller should be able to send just the fields they are changing:

```console runnable
$ mkdir -p ~/lab/utility-types

$ cd ~/lab/utility-types

$ cat > upd.ts <<'EOF'
type User = { id: number; name: string; admin: boolean }

function update(user: User, patch: Partial<User>): User {
  return { ...user, ...patch }
}

const ada: User = { id: 1, name: "Ada", admin: false }
console.log(JSON.stringify(update(ada, { name: "Ada Lovelace" })))
EOF

$ node upd.ts
{"id":1,"name":"Ada Lovelace","admin":false}
```

The `patch` parameter is `Partial<User>`, so `{ name: "Ada Lovelace" }` — a single field — is accepted, while the full `User` is still required for `user`. Without `Partial`, the caller would have to pass every field of `User` on every update. One utility turns a strict shape into a flexible one at the exact spot you need it.

## Every member optional

The whole of what `Partial` does is make an empty object legal, because nothing is required any more. Put a `Partial<User>` and a plain `User` side by side and assign `{}` to each:

```console runnable
$ cat > empty.ts <<'EOF'
type User = { id: number; name: string }
const draft: Partial<User> = {}
const full: User = {}
EOF

$ tsc --noEmit empty.ts
empty.ts(3,7): error TS2739: Type '{}' is missing the following properties from type 'User': id, name
```

The first line is silent — `{}` satisfies `Partial<User>`, because every member is optional. The second line fails with `TS2739`: a plain `User` still demands `id` and `name`. That contrast *is* `Partial`: it took the required shape and made every field skippable.

```quiz
id: ut-partial-empty
question: "What does `Partial<T>` do to the members of `T`?"
options:
  - text: "Makes every member optional, so a partial or empty object is accepted"
    correct: true
  - "Removes every member, leaving an empty type"
  - "Makes every member `readonly`"
  - "Turns every member's type into `undefined`"
explain: "`Partial<T>` adds the `?` modifier to each member. A value may then supply any subset of the keys, including none, which is why it is the right type for a patch."
```

## Required strips the optional back off

`Required<T>` is the mirror image: it removes the `?` from every member, making them all mandatory. This is the shape a config object has *after* its defaults are applied — the inputs were optional, but once resolved, every value is present. Ask for a `Required` object and leave a field out:

```console runnable
$ cat > req.ts <<'EOF'
type Options = { host?: string; port?: number }
const resolved: Required<Options> = { host: "localhost" }
EOF

$ tsc --noEmit req.ts
req.ts(2,7): error TS2741: Property 'port' is missing in type '{ host: string; }' but required in type 'Required<Options>'.
```

`Options` has two optional fields, so `{}` or `{ host: "..." }` would both satisfy it. But `Required<Options>` makes both mandatory, so leaving out `port` is `TS2741`. Use `Required` to prove, in the type, that a value has been fully filled in — a resolved configuration, a validated form, a record with no gaps left.

## Readonly freezes against reassignment

`Readonly<T>` marks every member `readonly`, so the compiler rejects any write to a field after the object is built:

```console runnable
$ cat > ro.ts <<'EOF'
type User = { id: number; name: string }
const u: Readonly<User> = { id: 1, name: "Ada" }
u.name = "Grace"
EOF

$ tsc --noEmit ro.ts
ro.ts(3,3): error TS2540: Cannot assign to 'name' because it is a read-only property.
```

Building the object is fine; *reassigning* `u.name` is `TS2540`. This is a compile-time guarantee only — `readonly` is erased from the output and nothing stops a cast or plain JavaScript from mutating the object at runtime. What it buys you is that your own code cannot accidentally write to a value you meant to keep fixed, and the intent is visible to every reader.

```quiz
id: ut-readonly-error
question: "What is the error when you assign to a member of a `Readonly<T>` value?"
options:
  - text: "`TS2540` — cannot assign to a read-only property"
    correct: true
  - "`TS2741` — property is missing"
  - "`TS2322` — type is not assignable"
  - "No error; `Readonly` is a hint only"
explain: "`Readonly<T>` adds the `readonly` modifier to every member, so writing to one is `TS2540`. It is checked at compile time and erased at runtime."
```

## Reading them in a declaration

Emit a declaration file for all three and you see the compiler keeps the utility name rather than expanding it — the wrapper *is* the type:

```console runnable
$ cat > shapes.ts <<'EOF'
type User = { id: number; name: string; admin: boolean }
type Draft = Partial<User>
type Strict = Required<Draft>
type Frozen = Readonly<User>
declare const d: Draft
declare const s: Strict
declare const f: Frozen
EOF

$ tsc --declaration --emitDeclarationOnly shapes.ts

$ cat shapes.d.ts
type User = {
    id: number;
    name: string;
    admin: boolean;
};
type Draft = Partial<User>;
type Strict = Required<Draft>;
type Frozen = Readonly<User>;
declare const d: Draft;
declare const s: Strict;
declare const f: Frozen;
```

The compiler prints `Partial<User>`, not the expanded `{ id?: number; ... }`, to keep declarations short and legible — the name carries the meaning. Note `Strict` is `Required<Draft>`: you can stack them, and `Required<Partial<User>>` lands back at a type where every member is required again. The utilities compose because each is just a mapped type over the one inside it.

```mistakes
- **Reaching for `Partial` on a value that must be complete.** `Partial` is for patches and in-progress objects. A function that needs a whole record should keep the strict type, or the missing fields surface as `undefined` at runtime.
- **Expecting `Readonly` to stop runtime mutation.** `readonly` is a compile-time check, erased from the output. A cast or plain JavaScript can still write to the object. Use `Object.freeze` when you need the runtime guarantee as well.
- **Forgetting `Partial` is shallow.** `Partial<T>` makes the top-level members optional, not the members of nested objects. A nested shape needs its own `Partial`, or a recursive utility you write yourself.
- **Using `Required<T>` and assuming the values are non-null.** `Required` removes `?`, which means the key must be present — but if a member's type includes `undefined` on its own (`name: string | undefined`), the key is still required while the value can be `undefined`. `?` and `| undefined` are not the same thing.
```

## Practice

```task
id: ut-partial-patch
title: Type a patch function with Partial
goal: |
  Work in `~/lab/utility-types`. Write `patch.ts` with a `type Settings = { theme: string; fontSize: number; wrap: boolean }`, a function `apply(base: Settings, change: Partial<Settings>): Settings` that returns `{ ...base, ...change }`, and a call that changes only `fontSize` from a base of `{ theme: "dark", fontSize: 12, wrap: true }`. Print the result as JSON.

  It must type-check cleanly under strict, and running it must print exactly:

  ```
  {"theme":"dark","fontSize":16,"wrap":true}
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'The `change` parameter is `Partial<Settings>`, so a single-key object is valid.'
  - 'Merge with `{ ...base, ...change }`.'
  - 'Print with `console.log(JSON.stringify(apply(base, { fontSize: 16 })))`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict patch.ts && echo clean
    expect: clean
  - name: It types the change parameter as Partial
    run: cd /home/learner/lab/utility-types && grep -qF 'Partial<Settings>' patch.ts && echo ok
    expect: ok
  - name: Running it prints the merged settings
    run: cd /home/learner/lab/utility-types && node patch.ts
    expect: '{"theme":"dark","fontSize":16,"wrap":true}'
solution: |
  cd ~/lab/utility-types
  cat > patch.ts <<'EOF'
  type Settings = { theme: string; fontSize: number; wrap: boolean }
  function apply(base: Settings, change: Partial<Settings>): Settings {
    return { ...base, ...change }
  }
  const base: Settings = { theme: "dark", fontSize: 12, wrap: true }
  console.log(JSON.stringify(apply(base, { fontSize: 16 })))
  EOF
  tsc --noEmit --strict patch.ts
  node patch.ts
```

```task
id: ut-readonly-guard
title: Freeze a record with Readonly
goal: |
  Still in `~/lab/utility-types`, write `frozen.ts` with a `type Account = { id: number; owner: string }`, a `const acct: Readonly<Account> = { id: 7, owner: "ada" }`, and a line that reads and prints `acct.owner`. Then add a commented-out line showing the write that would fail.

  Confirm the file type-checks cleanly under strict, and that a grep proves the type is `Readonly<Account>`. Running it must print exactly:

  ```
  ada
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'Type the constant as `Readonly<Account>`.'
  - 'Reading a member is fine; only assignment is blocked.'
  - 'Print with `console.log(acct.owner)`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict frozen.ts && echo clean
    expect: clean
  - name: It freezes the record with Readonly
    run: cd /home/learner/lab/utility-types && grep -qF 'Readonly<Account>' frozen.ts && echo ok
    expect: ok
  - name: Running it prints the owner
    run: cd /home/learner/lab/utility-types && node frozen.ts
    expect: ada
solution: |
  cd ~/lab/utility-types
  cat > frozen.ts <<'EOF'
  type Account = { id: number; owner: string }
  const acct: Readonly<Account> = { id: 7, owner: "ada" }
  // acct.owner = "grace"  // TS2540: cannot assign to a read-only property
  console.log(acct.owner)
  EOF
  tsc --noEmit --strict frozen.ts
  node frozen.ts
```
