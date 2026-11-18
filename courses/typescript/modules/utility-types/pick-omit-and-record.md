---
id: pick-omit-and-record
title: "Pick, Omit and Record"
summary: "Three utilities build a new object type from the keys of an existing one. `Pick<T, K>` keeps only the keys you name. `Omit<T, K>` keeps every key except the ones you name. `Record<K, V>` builds a new object type that maps a chosen set of keys to one value type. This lesson derives a public view and a safe view of a record with `Pick` and `Omit`, builds a permission table with `Record` and shows a trap: `Pick` rejects a key that does not exist, but `Omit` accepts a misspelled key without an error, because its key parameter is not constrained to the keys of the type."
minutes: 25
objectives:
  - "Keep a subset of keys with `Pick<T, K>`"
  - "Drop a subset of keys with `Omit<T, K>`"
  - "Build an object type from keys and one value type with `Record<K, V>`"
  - "Know why a misspelled key is an error in `Pick` but not in `Omit`"
  - "Choose between `Pick` and `Omit` by which list of keys is shorter and changes less"
sources:
  - title: "TypeScript Handbook: Utility Types"
    url: https://www.typescriptlang.org/docs/handbook/utility-types.html
  - title: "TypeScript Handbook: keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
resources:
  - title: "TypeScript Source: lib.es5.d.ts"
    url: https://github.com/microsoft/typescript-go/blob/main/internal/bundled/libs/lib.es5.d.ts
    kind: reference
    note: "The standard library file that defines `Pick`, `Record` and `Omit`. `Omit` is declared as `Omit<T, K extends keyof any> = Pick<T, Exclude<keyof T, K>>`, and the constraint `keyof any` is why its key parameter accepts any key."
  - title: "MDN: Object"
    url: https://developer.mozilla.org/en-US/docs/Web/JavaScript/Reference/Global_Objects/Object
    kind: docs
    note: "The reference for plain JavaScript objects. A `Record<K, V>` types a plain object whose keys all hold one kind of value."
---

## Three ways to shape an object type

The modifier utilities change the modifiers on the members, and these three change the set of keys. `Pick<T, K>` keeps the keys in `K` and drops the rest. `Omit<T, K>` does the reverse and keeps every key except the ones in `K`. `Record<K, V>` starts from nothing and builds an object type whose keys are `K` and whose values are all `V`. Together they cover most cases where you need a type similar to an existing one.

`Pick` gives you a narrower view of a type. From a full `User`, derive the shape that a public API should return, with only the safe fields, and use `Omit` for a second view without the password. Then assign an empty object to each view, so that the compiler lists the keys that each one requires:

```console runnable
$ mkdir -p ~/lab/utility-types

$ cd ~/lab/utility-types

$ cat > views.ts <<'EOF'
type User = { id: number; name: string; email: string; password: string }
type PublicUser = Pick<User, "id" | "name">
type SafeUser = Omit<User, "password">
const p: PublicUser = {}
const s: SafeUser = {}
EOF

$ tsc --noEmit views.ts
views.ts(4,7): error TS2739: Type '{}' is missing the following properties from type 'PublicUser': id, name
views.ts(5,7): error TS2739: Type '{}' is missing the following properties from type 'SafeUser': id, name, email
```

`PublicUser` requires `id` and `name`, the two keys you picked. `SafeUser` requires `id`, `name` and `email`, every key except `password`. The two utilities reach the same kind of result from opposite directions: `Pick` names the keys to keep, and `Omit` names the keys to drop. Choose the one whose list is shorter and less likely to change. A view of two fields out of twenty calls for `Pick`, and a record with one secret to hide calls for `Omit`.

```quiz
id: ut-pick-omit-dual
question: "`Omit<T, K>` is equivalent to which expression?"
options:
  - text: "`Pick<T, Exclude<keyof T, K>>`, which picks every key except those in `K`"
    correct: true
  - "`Partial<Pick<T, K>>`, because the omitted keys become optional"
  - "`Record<K, T[K]>`, because it rebuilds the type without the keys in `K`"
  - "`Readonly<Pick<T, K>>`, because the omitted keys can no longer be written"
explain: "`Omit` is defined as `Pick<T, Exclude<keyof T, K>>`. It takes all the keys, excludes the ones in `K` and picks the rest. Its own constraint is `K extends keyof any`, not `keyof T`, which is why a misspelled key gets through."
```

## Record builds a type from keys and one value

`Record<K, V>` builds a type instead of narrowing one. Give it a union of keys and a value type, and every key is required and holds that value type. It is the right type for a lookup table with known keys:

```console runnable
$ cat > record.ts <<'EOF'
type Role = "admin" | "editor" | "viewer"
type Access = Record<Role, boolean>

const perms: Access = { admin: true, editor: true, viewer: false }
const scores: Record<string, number> = {}
scores["ada"] = 90
console.log(perms.editor, scores["ada"])
EOF

$ node record.ts
true 90
```

The program prints `true 90`, the `editor` permission and the score stored under `"ada"`. `Record<Role, boolean>` requires exactly the three role keys, each with a boolean. Leave one out, and the assignment fails with `TS2741`, the error for a missing property, as in `Property 'viewer' is missing in type '{ admin: true; editor: true; }' but required in type 'Access'`.

`Record<string, number>` is the open version. It allows any string key, each holding a number, which is how you type a dictionary whose keys are not known in advance. The first is a closed table and the second is a dictionary. Both are `Record`, and the only difference is whether the key type is a finite union or `string`. With a `string` key, reading a key that was never set returns `undefined` at runtime, but the type of `scores["bob"]` is still `number`, unless the `noUncheckedIndexedAccess` option is on.

## Omit accepts a misspelled key

`Pick<T, K>` constrains `K` to `keyof T`, so a misspelled key is a compile error. `Omit<T, K>` does not. Its `K` is constrained only to `keyof any`, which is `string | number | symbol`, so a misspelled key is accepted without an error, and nothing is dropped. Put the same typo in each, and only one fails:

```console runnable
$ cat > typo.ts <<'EOF'
type User = { id: number; name: string; password: string }
type Picked = Pick<User, "passwrd">
type Omitted = Omit<User, "passwrd">
EOF

$ tsc --noEmit typo.ts
typo.ts(2,26): error TS2344: Type '"passwrd"' does not satisfy the constraint 'keyof User'.
```

Only the `Pick` line fails, with `TS2344`, because `"passwrd"` does not satisfy the constraint `keyof User`. The position `(2,26)` points at the string `"passwrd"`. The `Omit` line compiles. You meant to drop `password`, but because the key is misspelled, `Omit` drops nothing, and the secret stays in the type. To see it, build a value of the misspelled `Omit` type without the field:

```console runnable
$ cat > proof.ts <<'EOF'
type User = { id: number; name: string; password: string }
type Oops = Omit<User, "passwrd">
const o: Oops = { id: 1, name: "ada" }
EOF

$ tsc --noEmit proof.ts
proof.ts(3,7): error TS2741: Property 'password' is missing in type '{ id: number; name: string; }' but required in type 'Oops'.
```

`TS2741` says that `password` is still required in `Oops`, so the `Omit` removed nothing. If you want the compiler to check the keys, write your own alias with the stricter constraint and use it in place of `Omit`:

```console runnable
$ cat > strict.ts <<'EOF'
type StrictOmit<T, K extends keyof T> = Omit<T, K>

type User = { id: number; name: string; password: string }
type Safe = StrictOmit<User, "passwrd">
EOF

$ tsc --noEmit strict.ts
strict.ts(4,30): error TS2344: Type '"passwrd"' does not satisfy the constraint 'keyof User'.
```

`StrictOmit` passes its arguments straight to `Omit`, but its `K extends keyof T` constraint makes the typo the same `TS2344` error that `Pick` gave. The writing-your-own-utilities lesson uses the same constraint in `PartialBy`.

```quiz
id: ut-omit-typo
question: "`type Safe = Omit<User, \"passwrd\">` has a misspelled key. What happens?"
options:
  - text: "It compiles and drops nothing, because `Omit`'s key is not constrained to `keyof User`"
    correct: true
  - "`TS2344`, because the key does not satisfy `keyof User`"
  - "It drops the closest matching key, `password`"
  - "`TS2741`, because a property is missing"
explain: "`Omit<T, K>` accepts any `string | number | symbol` as `K`, so a misspelled key is allowed and removes nothing. `Pick` constrains `K` to `keyof T`, so the same typo there fails with `TS2344`."
```

## Practice

```task
id: ut-pick-view
title: Derive a public view with Pick
goal: |
  Work in `~/lab/utility-types`. Write `profile.ts` with a type `Account = { id: number; handle: string; email: string; token: string }`, a derived type `Card = Pick<Account, "id" | "handle">` and a constant `const card: Card = { id: 9, handle: "ada" }`. Print `card.handle`.

  `Card` has only `id` and `handle`. The file must type-check under `strict`, and the output must be exactly:

  ```
  ada
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'Use `Pick<Account, "id" | "handle">`.'
  - 'A value with `email` or `token` would fail the excess property check.'
  - 'Print with `console.log(card.handle)`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict profile.ts && echo clean
    expect: clean
  - name: It derives the view with Pick
    run: cd /home/learner/lab/utility-types && grep -qF 'Pick<Account,' profile.ts && echo ok
    expect: ok
  - name: Running it prints the handle
    run: cd /home/learner/lab/utility-types && node profile.ts
    expect: ada
solution: |
  cd ~/lab/utility-types
  cat > profile.ts <<'EOF'
  type Account = { id: number; handle: string; email: string; token: string }
  type Card = Pick<Account, "id" | "handle">
  const card: Card = { id: 9, handle: "ada" }
  console.log(card.handle)
  EOF
  tsc --noEmit --strict profile.ts
  node profile.ts
```

```task
id: ut-record-table
title: Build a lookup table with Record
goal: |
  Still in `~/lab/utility-types`, write `labels.ts` with a type `Status = "open" | "closed" | "merged"`, a constant `const label: Record<Status, string> = { open: "Open", closed: "Closed", merged: "Merged" }` and a line that prints `label.merged`.

  The `Record` requires all three status keys. The file must type-check under `strict`, and the output must be exactly:

  ```
  Merged
  ```
setup: |
  mkdir -p /home/learner/lab/utility-types
hints:
  - 'Use `Record<Status, string>`.'
  - 'All three keys, `open`, `closed` and `merged`, are required.'
  - 'Print with `console.log(label.merged)`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/utility-types && tsc --noEmit --strict labels.ts && echo clean
    expect: clean
  - name: It builds the table with Record
    run: cd /home/learner/lab/utility-types && grep -qF 'Record<Status, string>' labels.ts && echo ok
    expect: ok
  - name: Running it prints the merged label
    run: cd /home/learner/lab/utility-types && node labels.ts
    expect: Merged
solution: |
  cd ~/lab/utility-types
  cat > labels.ts <<'EOF'
  type Status = "open" | "closed" | "merged"
  const label: Record<Status, string> = { open: "Open", closed: "Closed", merged: "Merged" }
  console.log(label.merged)
  EOF
  tsc --noEmit --strict labels.ts
  node labels.ts
```
