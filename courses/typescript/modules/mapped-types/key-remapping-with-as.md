---
id: key-remapping-with-as
title: "Key remapping with as"
summary: "By default a mapped type keeps each key's name. An `as` clause changes that: `[K in keyof T as NewKey]` lets you rename every key — most often with a template literal type like `` `get${Capitalize<K>}` `` — or drop a key entirely by remapping it to `never`. Renaming builds types like a getter interface from a data shape; filtering with `never` keeps only the keys you want, such as the non-method members of a type. This lesson does both, and reads each result back from the error the compiler prints when a value does not match."
minutes: 25
objectives:
  - "Rename every key of a mapped type with an `as` clause"
  - "Use a template literal type to compute the new key name"
  - "Drop a key by remapping it to `never`"
  - "Filter a type to a subset of its members with `as ... ? never : K`"
  - "Read a remapped shape back from a compiler error"
sources:
  - title: "TypeScript Handbook: Key Remapping via as"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html#key-remapping-via-as
  - title: "TypeScript Handbook: Template Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/template-literal-types.html
  - title: "TypeScript Handbook: Conditional Types"
    url: https://www.typescriptlang.org/docs/handbook/2/conditional-types.html
resources:
  - title: "TypeScript Handbook: Intrinsic String Types"
    url: https://www.typescriptlang.org/docs/handbook/2/template-literal-types.html#uppercasestringtype
    kind: reference
    note: "`Capitalize`, `Uppercase`, `Lowercase` and `Uncapitalize` are the built-in string transforms the `as` clause uses to compute a new key name. Full template-literal-type machinery is the module [[template-literal-types]]."
  - title: "TypeScript Handbook: The never type"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html#the-never-type
    kind: docs
    note: "Remapping a key to `never` removes it. `never` as a key means \"no key at all,\" which is why it is the filter. The module [[the-top-and-bottom]] covers `never` in full."
---

## Renaming keys

An `as` clause sits after the key binding and replaces each key with whatever type you write. The new key is usually computed from the old one with a **template literal type** — a string type with `${...}` holes, where `Capitalize<K>` upper-cases the first letter. Build a getter interface from a plain data type:

```console runnable
$ mkdir -p ~/lab/mapped-types

$ cd ~/lab/mapped-types

$ cat > getters.ts <<'EOF'
type User = { name: string; age: number }
type Getters = { [K in keyof User as `get${Capitalize<string & K>}`]: () => User[K] }
EOF

$ tsc --declaration --emitDeclarationOnly getters.ts

$ cat getters.d.ts
type User = {
    name: string;
    age: number;
};
type Getters = {
    [K in keyof User as `get${Capitalize<string & K>}`]: () => User[K];
};
```

The `as` clause renames each key: `name` becomes `getName`, `age` becomes `getAge`, and each value becomes a function returning the original type. The `string & K` is a small necessity — `K` ranges over `string | number | symbol`, and `Capitalize` needs a `string`, so intersecting with `string` narrows it. To see the resolved keys, make a value that is missing them:

```console runnable
$ cat > getters.ts <<'EOF'
type User = { name: string; age: number }
type Getters = { [K in keyof User as `get${Capitalize<string & K>}`]: () => User[K] }
const g: Getters = {}
EOF

$ tsc --noEmit getters.ts
getters.ts(3,7): error TS2739: Type '{}' is missing the following properties from type 'Getters': getAge, getName
```

The error lists `getAge` and `getName` — proof the keys were renamed. A template literal in the `as` clause is the standard way to derive one interface's names from another's.

```quiz
id: mt-as-rename
question: "What does `[K in keyof T as `get${Capitalize<string & K>}`]` do to a key `name`?"
options:
  - text: "Renames it to `getName`"
    correct: true
  - "Leaves it as `name` and adds a `get` value"
  - "Removes the `name` key"
  - "Renames it to `name_get`"
explain: "The `as` clause replaces the key with the template literal result. `Capitalize<\"name\">` is `\"Name\"`, so `` `get${...}` `` produces `getName`. The `string & K` narrows `K` to a string for `Capitalize`."
```

## Filtering keys with never

The `as` clause has a second, equally important use: remap a key to `never` and it disappears from the result. Pair that with a conditional type — `Condition ? never : K` — and you keep only the keys that fail the condition. A classic use is stripping the method members from a type, keeping the data:

```console runnable
$ cat > dataonly.ts <<'EOF'
type User = { id: number; name: string; onSave: () => void; onLoad: () => void }
type DataOnly = { [K in keyof User as User[K] extends Function ? never : K]: User[K] }
EOF

$ tsc --declaration --emitDeclarationOnly dataonly.ts

$ cat dataonly.d.ts
type User = {
    id: number;
    name: string;
    onSave: () => void;
    onLoad: () => void;
};
type DataOnly = {
    [K in keyof User as User[K] extends Function ? never : K]: User[K];
};
```

The condition reads: for each key, if its value is a function (`extends Function`), remap the key to `never` and drop it; otherwise keep the key `K`. Confirm the function keys are gone by trying to supply one:

```console runnable
$ cat > dataonly.ts <<'EOF'
type User = { id: number; name: string; onSave: () => void; onLoad: () => void }
type DataOnly = { [K in keyof User as User[K] extends Function ? never : K]: User[K] }
const d: DataOnly = { id: 1, name: "Ada", onSave: () => {} }
EOF

$ tsc --noEmit dataonly.ts
dataonly.ts(3,43): error TS2353: Object literal may only specify known properties, and 'onSave' does not exist in type 'DataOnly'.
```

`onSave` "does not exist in type `DataOnly`" — it was filtered out, along with `onLoad`, because both are functions. The conditional in the `as` clause (`extends ... ? never : K`) is a preview of [[conditional-types]]; here it only decides, per key, between keeping the name and erasing it.

```mistakes
- **Forgetting `string & K` before `Capitalize`.** `K` can be `string | number | symbol`, but `Capitalize` needs a `string`. Intersect with `string` first, or the compiler rejects the template.
- **Thinking `as` changes the value type.** The `as` clause renames or removes the *key*. The value is still whatever you write after the colon; change that separately.
- **Expecting a removed key to error loudly.** Remapping to `never` silently drops the key — there is no warning. If a key you expected is missing, check whether an `as ... ? never` condition matched it.
- **Writing the filter condition backwards.** `extends Function ? never : K` *drops* functions. Swap the branches — `extends Function ? K : never` — to keep only the functions instead.
```

## Practice

```task
id: mt-as-prefix
title: Prefix every key
goal: |
  Work in `~/lab/mapped-types`. Write `prefixed.ts` with a mapped type `Prefixed<T> = { [K in keyof T as `field_${string & K}`]: T[K] }`, apply it to `type Row = { id: number; name: string }`, and build a value using the renamed keys `field_id` and `field_name`. Print `value.field_id`.

  It must type-check cleanly under strict, and running it must print exactly:

  ```
  42
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'The `as` clause computes the new key: `` `field_${string & K}` ``.'
  - 'The renamed keys are `field_id` and `field_name`.'
  - 'Build `{ field_id: 42, field_name: "Ada" }` and print `value.field_id`.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/mapped-types && tsc --noEmit --strict prefixed.ts && echo clean
    expect: clean
  - name: It remaps keys with an as clause
    run: cd /home/learner/lab/mapped-types && grep -q ' as ' prefixed.ts && echo ok
    expect: ok
  - name: Running it prints the renamed field
    run: cd /home/learner/lab/mapped-types && node prefixed.ts
    expect: '42'
solution: |
  cd ~/lab/mapped-types
  cat > prefixed.ts <<'EOF'
  type Prefixed<T> = { [K in keyof T as `field_${string & K}`]: T[K] }
  type Row = { id: number; name: string }
  const value: Prefixed<Row> = { field_id: 42, field_name: "Ada" }
  console.log(value.field_id)
  EOF
  tsc --noEmit --strict prefixed.ts
  node prefixed.ts
```

```task
id: mt-as-filter
title: Keep only the string-valued keys
goal: |
  Still in `~/lab/mapped-types`, write `strings.ts` with a mapped type `StringKeys<T> = { [K in keyof T as T[K] extends string ? K : never]: T[K] }`, apply it to `type Mixed = { id: number; name: string; email: string }`, and build a value with only the string-valued keys `name` and `email`. Print `value.name`.

  It must type-check cleanly under strict, and running it must print exactly:

  ```
  Ada
  ```
setup: |
  mkdir -p /home/learner/lab/mapped-types
hints:
  - 'The condition `T[K] extends string ? K : never` keeps string members and drops the rest.'
  - 'The resulting type has only `name` and `email`; `id` was filtered out.'
  - 'A value with an `id` key would now be rejected.'
checks:
  - name: The file type-checks cleanly under strict
    run: cd /home/learner/lab/mapped-types && tsc --noEmit --strict strings.ts && echo clean
    expect: clean
  - name: It filters keys with never in an as clause
    run: cd /home/learner/lab/mapped-types && grep -q 'never' strings.ts && echo ok
    expect: ok
  - name: Running it prints the kept string value
    run: cd /home/learner/lab/mapped-types && node strings.ts
    expect: Ada
solution: |
  cd ~/lab/mapped-types
  cat > strings.ts <<'EOF'
  type StringKeys<T> = { [K in keyof T as T[K] extends string ? K : never]: T[K] }
  type Mixed = { id: number; name: string; email: string }
  const value: StringKeys<Mixed> = { name: "Ada", email: "ada@corp.io" }
  console.log(value.name)
  EOF
  tsc --noEmit --strict strings.ts
  node strings.ts
```
