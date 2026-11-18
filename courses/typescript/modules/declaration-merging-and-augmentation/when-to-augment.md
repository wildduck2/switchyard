---
id: when-to-augment
title: "When to augment"
summary: "Augmentation is the right tool in one situation: a type that you depend on but do not own is missing something that your code needs, and editing the source would mean forking the library and maintaining your own copy. This lesson follows that decision from start to finish. It shows the `TS2353` error that raises the question, the augmentation that answers it while you stay on the upstream version, and when a wrapper or a pull request to the library is the better choice."
minutes: 25
objectives:
  - "Identify the situation where augmentation is the right tool, extending a type that you do not own"
  - "Read the error that raises the question, and resolve it with an augmentation"
  - "Stay on the upstream version instead of forking a dependency"
  - "Weigh augmentation against a wrapper type or an upstream change"
  - "Document an augmentation, so that the next reader knows why it exists"
sources:
  - title: "TypeScript Handbook: Declaration Merging (Module Augmentation)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#module-augmentation
  - title: "TypeScript Handbook: Declaration Files (Library Structures)"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/library-structures.html
  - title: "TypeScript Handbook: Do's and Don'ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The handbook chapter on declaration merging. Its module augmentation section names two limits: an augmentation can only patch existing declarations, not add new top-level ones, and a default export cannot be augmented."
  - title: "TypeScript Handbook: Modules (Reference)"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "The handbook's modules reference. Its module resolution sections explain how a relative specifier such as `./host` finds a file, which is how `declare module` finds the module that it augments."
---

## The one situation that calls for augmentation

Most code needs no declaration merging at all, because a distinct interface or a plain function is clearer. Augmentation is the best answer in one situation, when a type that you depend on but do not own is missing something that your code needs. You cannot edit the type, because it lives in a dependency. Editing it there means forking the library and maintaining your own copy of it from then on.

Here a small local file stands in for a published package. It exports a config type and a function:

```console runnable
$ mkdir -p ~/lab/declaration-merging-and-augmentation/decide

$ cd ~/lab/declaration-merging-and-augmentation/decide

$ cat > host.ts <<'EOF'
export interface PluginConfig {
  name: string
}

export function register(c: PluginConfig): string {
  return "registered " + c.name
}
EOF
```

Your code needs a `priority` on each config, which the library did not plan for. Add it to the object, and the compiler stops you, because `PluginConfig` has no such member:

```console runnable
$ cat > no-aug.ts <<'EOF'
import { register, type PluginConfig } from "./host"

const c: PluginConfig = { name: "logger", priority: 5 }
console.log(register(c))
EOF

$ tsc --noEmit no-aug.ts
no-aug.ts(3,43): error TS2353: Object literal may only specify known properties, and 'priority' does not exist in type 'PluginConfig'.
```

The position `(3,43)` points at `priority`. An object literal assigned to a typed variable may only have the properties that the type knows, so the extra `priority` is the excess property error `TS2353`. The type that you depend on does not have the field, and you cannot add it to `host.ts` without owning a fork. Augmentation fills this gap.

## An augmentation instead of a fork

Reopen `PluginConfig` from your own file with `declare module "./host"`, and add `priority` as an optional member. The error goes away, and the library stays untouched:

```console runnable
$ cat > use-host.ts <<'EOF'
import { register, type PluginConfig } from "./host"

declare module "./host" {
  interface PluginConfig {
    priority?: number
  }
}

const a: PluginConfig = { name: "logger", priority: 5 }
const b: PluginConfig = { name: "cache" }
console.log(register(a), a.priority)
console.log(register(b))
EOF

$ tsc --noEmit use-host.ts

$ echo "exit $?"
exit 0
```

`tsc` prints nothing and exits with `0`. Run it, and both configs work, the one with a priority and the one without:

```console runnable
$ tsx use-host.ts
registered logger 5
registered cache
```

`console.log(register(a), a.priority)` prints its two arguments separated by a space, `registered logger` and `5`. The second line, `registered cache`, comes from the config without a priority.

Two things make this a good augmentation. First, it only adds an optional member. Code that never sets a priority still type-checks, so the change breaks nothing. Second, you stay on the upstream version. When the library ships `2.1.0`, you take the update as usual, and the augmentation stays in your own source. A fork would give you a merge conflict on every upstream release. If a later release adds its own `priority` with a different type, the compiler reports `TS2717` at your augmentation, which tells you to update or remove it.

```quiz
id: wa-when
question: "Which situation is the clearest case for module augmentation?"
options:
  - text: "A type that a dependency exports lacks a member that your code needs, and editing it would mean forking the dependency"
    correct: true
  - "You want to rename a function in your own module, because an augmentation can rename members"
  - "Two of your own interfaces should share members, because merging is how interfaces share"
  - "You need a new type that nothing else defines, because augmentation creates types"
explain: "Augmentation is for extending a type that you do not own. In your own code, a normal edit or a distinct type is clearer. Two of your interfaces share members with `extends`, and a new type needs no augmentation at all."
```

## When something else is better

Augmentation fits the case above, but it is not always the right choice. Weigh it against two alternatives. A wrapper is your own type or function built on the library's. It is better when the addition is your concept and not a gap in the library. The wrapper keeps your model in your own code and leaves the library's types unchanged for everyone else who reads them. An upstream change is a pull request that adds the member to the library itself. It is better when the gap affects every user, because then everyone benefits and you carry no local patch. Augment when the need is specific to your project and an upstream change is impractical. Wrap when the concept is yours, and contribute when the gap affects everyone.

Whichever you choose, document a global or module augmentation and make it easy to find. Keep it in one file with a clear name, and add a comment that says which version of which dependency it patches and why. Then the next reader, who may be you a year later, knows that it exists and when it can be removed. Without that comment, a member appears on the type with no visible source. [[declaration-files]], [[typing-an-untyped-library]] and [[ambient-and-global-types]] cover the related techniques for describing external code from scratch instead of extending it.

```quiz
id: wa-alternative
question: "A library is missing a member that would be useful to everyone who uses it, not only you. What is usually the best response?"
options:
  - text: "Contribute the member upstream, so that every user gets it and you carry no local patch"
    correct: true
  - "Augment it locally and keep the patch, because a local patch never needs updates"
  - "Fork the library and maintain your own copy, because a fork gives you full control"
  - "Turn off type-checking for that import, because the member then needs no type"
explain: "A gap that affects every user is best fixed upstream. Everyone benefits, and you hold no local patch. Augmentation is for needs specific to your project, and a fork or turning off checks costs more than either."
```

```mistakes
- **Forking a dependency to add one field.** You take on your own copy of the library and a merge conflict on every upstream release. Augment the type in your own code instead.
- **Augmenting what is your own concept.** If the addition is your model and not a gap in the library, a wrapper type keeps it in your own code and leaves the dependency unchanged.
- **Making the augmented member required.** A required member breaks every existing use of the type. Add new members as optional with `?`, unless you control every place that creates the type.
- **Leaving an augmentation undocumented.** The next reader sees a member with no visible source. Note the dependency, the version and the reason in one named file.
```

## Practice

```task
id: wa-augment-not-fork
title: Add a field to a type you do not own
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/lib`. Write two files:

  - `lib.ts`, which plays the dependency. It exports `interface Widget { id: string }` and `function describe(w: Widget): string { return w.id }`.
  - `use.ts`, which augments `./lib` to add an optional `label?: string` to `Widget`. It builds a widget with the id `w1` and a label, and a widget with the id `w2` and no label, and prints `describe(...)` for each.

  `use.ts` must type-check with `tsc --noEmit`, the check looks for `declare module "./lib"` in it, and the output of `tsx use.ts` must be exactly:

  ```
  w1
  w2
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/lib
hints:
  - 'In `use.ts`, write `declare module "./lib" { interface Widget { label?: string } }`.'
  - 'Make `label` optional with `?`, so that the widget without a label still type-checks.'
  - 'Run it with `tsx use.ts`.'
checks:
  - name: Both widgets are described
    run: cd /home/learner/lab/declaration-merging-and-augmentation/lib && tsx use.ts
    expect: |
      w1
      w2
  - name: It type-checks with the optional augmented field
    run: cd /home/learner/lab/declaration-merging-and-augmentation/lib && tsc --noEmit use.ts && echo clean
    expect: clean
  - name: label is added by augmenting the dependency
    run: cd /home/learner/lab/declaration-merging-and-augmentation/lib && grep -q 'declare module "./lib"' use.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/declaration-merging-and-augmentation/lib
  cat > lib.ts <<'EOF'
  export interface Widget {
    id: string
  }
  export function describe(w: Widget): string {
    return w.id
  }
  EOF
  cat > use.ts <<'EOF'
  import { describe, type Widget } from "./lib"

  declare module "./lib" {
    interface Widget {
      label?: string
    }
  }

  const a: Widget = { id: "w1", label: "first" }
  const b: Widget = { id: "w2" }
  console.log(describe(a))
  console.log(describe(b))
  EOF
  tsx use.ts
```

```task
id: wa-before-augment
title: Confirm the gap before you augment
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/lib`. Write `gap.ts`, which imports `Widget` from `./lib` and builds `const w: Widget = { id: "w3", label: "x" }`. Do not add an augmentation to this file.

  The check runs `tsc --noEmit gap.ts`, and its output must mention `TS2353` and `'label' does not exist`.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/lib
hints:
  - 'Do not add a `declare module` block in this file.'
  - 'Put an extra `label` on the object literal, so that the excess property check reports it.'
  - '`tsc --noEmit gap.ts` reports `TS2353` and names `label`.'
checks:
  - name: The extra field is an excess property error
    run: cd /home/learner/lab/declaration-merging-and-augmentation/lib && tsc --noEmit gap.ts 2>&1 | grep -q "TS2353" && echo caught
    expect: caught
  - name: The error names label
    run: cd /home/learner/lab/declaration-merging-and-augmentation/lib && tsc --noEmit gap.ts 2>&1 | grep -q "'label' does not exist" && echo yes
    expect: yes
solution: |
  cd ~/lab/declaration-merging-and-augmentation/lib
  cat > gap.ts <<'EOF'
  import { type Widget } from "./lib"

  const w: Widget = { id: "w3", label: "x" }
  EOF
  tsc --noEmit gap.ts
```
