---
id: partial-required-readonly
title: "Partial, Required and Readonly"
summary: "The three modifier utilities each change a modifier on every member of an object type. `Partial<T>` makes every member optional, which is the shape that an update or patch function needs. `Required<T>` removes the `?` again, which is the shape of a config object after its defaults are filled in. `Readonly<T>` marks every member read-only, so an assignment to a member is a compile error. This lesson uses each one where it fits, reads them back in a declaration file and watches the compiler reject a `Required` object with a missing field and a write to a `Readonly` field."
minutes: 24
objectives:
  - "Make every member optional with `Partial<T>` for a patch or update"
  - "Remove the optional modifier with `Required<T>`"
  - "Block writes to every member with `Readonly<T>`"
  - "Read how the three utilities appear in an emitted declaration"
  - "Recognize the errors that `Required<T>` and `Readonly<T>` produce, `TS2741` and `TS2540`"
sources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
resources:
  - title: "MDN: Object spread"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Operators/Spread_syntax
    kind: docs
    note: "The reference for spread syntax. A `Partial<T>` patch is usually merged with a spread, `{ ...base, ...patch }`, which is the runtime side of the update pattern in the first section."
  - title: "TypeScript Source: lib.es5.d.ts"
    url: https://github.com/microsoft/typescript-go/blob/main/internal/bundled/libs/lib.es5.d.ts
    kind: reference
    note: "The standard library file with the short definitions of `Partial`, `Required` and `Readonly`, each a mapped type over `keyof T`."
---

## Three utilities that rewrite modifiers

A utility type is a generic type that the standard library provides, ready to use with no import. The first three are the modifier utilities. Each one takes an object type and changes a modifier on every member. `Partial<T>` adds the optional modifier `?` and `Required<T>` removes it. `Readonly<T>` adds `readonly`. [[mapped-types]] showed that each of them is a short mapped type. This module puts them to work and, in its last lesson, builds new ones.

Start with `Partial<T>`. It makes every member optional, which is the shape that a patch or update function needs, because a caller sends only the fields that change:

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

The `patch` parameter is `Partial<User>`, so `{ name: "Ada Lovelace" }`, with a single field, is accepted, while the `user` parameter still requires a full `User`. The spread copies every field of `ada` and then overwrites `name` with the value from the patch, so the output keeps `id` and `admin` and shows the new name. Without `Partial`, the caller would have to pass every field of `User` on every update.

## Every member optional

Because `Partial` makes every member optional, even an empty object is a valid `Partial<User>`. Put a `Partial<User>` and a plain `User` side by side and assign `{}` to each:

```console runnable
$ cat > empty.ts <<'EOF'
type User = { id: number; name: string }
const draft: Partial<User> = {}
const full: User = {}
EOF

$ tsc --noEmit empty.ts
empty.ts(3,7): error TS2739: Type '{}' is missing the following properties from type 'User': id, name
```

Line 2 compiles, because `{}` satisfies `Partial<User>` when every member is optional. Line 3 fails with `TS2739`, and the position `(3,7)` points at `full`. The message lists the properties that a plain `User` still requires, `id` and `name`. The only difference between the two lines is `Partial`.

```quiz
id: ut-partial-empty
question: "What does `Partial<T>` do to the members of `T`?"
options:
  - text: "Makes every member optional, so a partial or empty object is accepted"
    correct: true
  - "Removes every member, so the result is an empty type"
  - "Makes every member `readonly`, so a partial object cannot change"
  - "Turns every member's type into `undefined`, because no value is known yet"
explain: "`Partial<T>` adds the `?` modifier to each member. A value may then supply any subset of the keys, including none, which is why it is the right type for a patch."
```

## Required strips the optional back off

`Required<T>` does the opposite. It removes the `?` from every member, so all of them are required. A config object has this shape after its defaults are applied. The inputs were optional, but once they are resolved, every value is present. Ask for a `Required` object and leave a field out:

```console runnable
$ cat > req.ts <<'EOF'
type Options = { host?: string; port?: number }
const resolved: Required<Options> = { host: "localhost" }
EOF

$ tsc --noEmit req.ts
req.ts(2,7): error TS2741: Property 'port' is missing in type '{ host: string; }' but required in type 'Required<Options>'.
```

`Options` has two optional fields, so `{}` and `{ host: "localhost" }` would both satisfy it. `Required<Options>` makes both fields required, so leaving out `port` fails with `TS2741`. With a single property missing, the compiler names that property, `Property 'port' is missing`, instead of listing the missing properties as `TS2739` does. The message names the target type as it was written, `Required<Options>`. Use `Required` to show in the type that a value is complete, such as a resolved configuration or a validated form.

## Readonly freezes against reassignment

`Readonly<T>` marks every member `readonly`, so the compiler rejects any write to a member after the object is created:

```console runnable
$ cat > ro.ts <<'EOF'
type User = { id: number; name: string }
const u: Readonly<User> = { id: 1, name: "Ada" }
u.name = "Grace"
EOF

$ tsc --noEmit ro.ts
ro.ts(3,3): error TS2540: Cannot assign to 'name' because it is a read-only property.
```

Creating the object on line 2 is fine. The assignment to `u.name` on line 3 fails with `TS2540`, and the position `(3,3)` points at `name`. This is only a compile-time guarantee. `readonly` is erased from the output, and nothing stops a type assertion or plain JavaScript from changing the object at runtime. What you get is that your own code cannot write by accident to a value that you meant to keep fixed, and every reader sees the intent.

```quiz
id: ut-readonly-error
question: "What is the error when you assign to a member of a `Readonly<T>` value?"
options:
  - text: "`TS2540`, which reports an assignment to a read-only property"
    correct: true
  - "`TS2741`, which reports a missing property"
  - "`TS2322`, because the new value's type is not assignable"
  - "No error, because `Readonly` is only a hint"
explain: "`Readonly<T>` adds the `readonly` modifier to every member, so writing to one fails with `TS2540`. The check happens at compile time, and the modifier is erased at runtime."
```

## Reading them in a declaration

Emit a declaration file for all three, and you see that the compiler keeps the utility names instead of expanding them:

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

The declaration file repeats each alias as it was written. `Draft` stays `Partial<User>` and is not expanded to `{ id?: number; ... }`, so the name still tells the reader what the type means. Only `User`, an object type literal, is printed over several lines with a semicolon after each member, which is how the emitter formats object types. `Strict` is `Required<Draft>`, so the utilities can be nested, and `Required<Partial<User>>` is a type whose members are all required again. They nest because each one is a mapped type over the type inside it.

```mistakes
- **Using `Partial` for a value that must be complete.** `Partial` is for patches and for objects that are still being built. A function that needs a whole record should keep the strict type, or the missing fields show up as `undefined` at runtime.
- **Expecting `Readonly` to stop changes at runtime.** `readonly` is a compile-time check, erased from the output. A type assertion or plain JavaScript can still write to the object. Use `Object.freeze` when you need the runtime guarantee as well.
- **Forgetting that `Partial` is shallow.** `Partial<T>` makes the top-level members optional, not the members of nested objects. A nested shape needs its own `Partial`, or a recursive utility that you write yourself.
- **Assuming that `Required<T>` removes `undefined` from every value.** `Required` removes `?`, so the key must be present. If a member's own type includes `undefined`, as in `name: string | undefined`, the key is required, but the value can still be `undefined`. `?` and `| undefined` are not the same thing.
```

## Practice

```task
id: ut-partial-patch
title: Type a patch function with Partial
goal: |
  Work in `~/lab/utility-types`. Write `patch.ts` with a type `Settings = { theme: string; fontSize: number; wrap: boolean }`, a function `apply(base: Settings, change: Partial<Settings>): Settings` that returns `{ ...base, ...change }` and a call that changes only `fontSize` to `16`, starting from a base of `{ theme: "dark", fontSize: 12, wrap: true }`. Print the result as JSON.

  The file must type-check under `strict`, and the output must be exactly:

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
  Still in `~/lab/utility-types`, write `frozen.ts` with a type `Account = { id: number; owner: string }`, a constant `const acct: Readonly<Account> = { id: 7, owner: "ada" }` and a line that prints `acct.owner`. Add the write that would fail, `acct.owner = "grace"`, as a comment, so the file still compiles. Without the comment marker, `tsc` reports `TS2540` with `Cannot assign to 'owner' because it is a read-only property`.

  The file must type-check under `strict`, and the output must be exactly:

  ```
  ada
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'Type the constant as `Readonly<Account>`.'
  - 'Reading a member is fine, and only an assignment is blocked.'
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
