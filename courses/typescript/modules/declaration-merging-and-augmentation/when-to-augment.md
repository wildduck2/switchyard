---
id: when-to-augment
title: "When to augment"
summary: "Augmentation earns its place in one specific situation: a type you depend on but do not own is missing something your code legitimately needs, and editing the source would mean forking and maintaining a divergent copy. This lesson works that decision end to end — the `TS2353` that forces the question, the augmentation that answers it while keeping you on the upstream version, and the judgement for when a wrapper or an upstream pull request is the better call instead."
minutes: 25
objectives:
  - "Identify the one situation augmentation is the right tool: extending a type you do not own"
  - "See the error that forces the choice, and resolve it with an augmentation"
  - "Keep on the upstream version instead of forking a dependency"
  - "Weigh augmentation against a wrapper type or an upstream change"
  - "Document an augmentation so the next reader knows why it exists"
sources:
  - title: "TypeScript Handbook: Declaration Merging — Module Augmentation"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#module-augmentation
  - title: "TypeScript Handbook: Declaration Files — Library Structures"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/library-structures.html
  - title: "TypeScript Handbook: Do's and Don'ts"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html
resources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
    kind: docs
    note: "The mechanics this lesson applies with judgement. Augmentation is the tool; this lesson is about when reaching for it is right."
  - title: "TypeScript Handbook: Modules — Reference"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html
    kind: reference
    note: "How module resolution finds the types you augment, and the related ways to describe external code in [[declaration-files]] and [[typing-an-untyped-library]]."
---

## The one situation that calls for augmentation

Declaration merging is a sharp tool, and most of the time the right amount of it is none — a distinct interface or a plain function is clearer. There is one situation where augmentation is genuinely the best answer: **a type you depend on but do not own is missing something your code legitimately needs.** You cannot just edit the type, because it lives in a dependency; editing it there means forking the library and maintaining a divergent copy forever.

Picture a small library — stand in for a published package — exporting a config type and a function:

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

Your code needs to carry a `priority` on each config, which the library never anticipated. Add it to the object and the compiler stops you, because `PluginConfig` has no such member:

```console runnable
$ cat > no-aug.ts <<'EOF'
import { register, type PluginConfig } from "./host"

const c: PluginConfig = { name: "logger", priority: 5 }
console.log(register(c))
EOF

$ tsc --noEmit no-aug.ts
no-aug.ts(3,43): error TS2353: Object literal may only specify known properties, and 'priority' does not exist in type 'PluginConfig'.
```

`TS2353` is the question made concrete: the type you depend on does not have the field, and you cannot reach into `host.ts` to add it without owning a fork. This is exactly the gap augmentation fills.

## The augmentation that keeps you upstream

Reopen `PluginConfig` from your own file with `declare module "./host"`, add `priority` as an optional member, and the gap closes — without touching the library:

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

Type-checks clean. Run it and both configs work — the one with a priority and the one without:

```console runnable
$ tsx use-host.ts
registered logger 5
registered cache
```

Two things make this a good augmentation. It is **additive and optional** — `priority?` means existing code that never set a priority still type-checks, so the change breaks nothing. And it keeps you on the **upstream version**: when the library ships `2.1.0`, you take the update like any other, and your augmentation rides along in your own source. A fork would have cost you a merge conflict on every upstream release, forever.

```quiz
id: wa-when
question: "Which situation is the clearest case for module augmentation?"
options:
  - text: "A dependency's exported type is missing a member your code needs, and you cannot edit the dependency without forking it"
    correct: true
  - "You want to rename a function in your own module"
  - "Two of your own interfaces should share members"
  - "You need a brand-new type that nothing else defines"
explain: "Augmentation shines when you must extend a type you do not own. For your own code, a normal edit or a distinct type is clearer; a brand-new type needs no augmentation at all."
```

## When something else is better

Augmentation is right for the case above, but it is not always right. Weigh it against two alternatives. A **wrapper** — your own type or function that composes the library's — is better when the addition is really *your* concept rather than a gap in theirs: wrapping keeps your model in your namespace and leaves the dependency's types untouched for everyone else reading them. And an **upstream change** — a pull request adding the member to the library itself — is better still when the gap is general, because then every user benefits and you carry no local patch at all. Augment when the need is specific to your project and upstreaming is impractical; wrap when the concept is yours; contribute when the gap is everyone's.

Whatever you choose, a global or module augmentation should be **documented and findable**: keep it in one clearly named file, with a comment saying which version of which dependency it patches and why, so the next reader — possibly you, a year on — knows it exists and when it can be removed. An undocumented augmentation is a type that no one can explain, surfacing a member that appears to come from nowhere. The related techniques for describing external code from scratch, rather than extending it, are [[declaration-files]], [[typing-an-untyped-library]], and [[ambient-and-global-types]].

```quiz
id: wa-alternative
question: "A library is missing a member that would be useful to everyone who uses it, not just you. What is usually the best response?"
options:
  - text: "Contribute the member upstream, so every user gets it and you carry no local patch"
    correct: true
  - "Augment it locally and keep the patch forever"
  - "Fork the library and maintain your own copy"
  - "Disable type-checking for that import"
explain: "A general gap is best fixed upstream — everyone benefits and you hold no local patch. Augmentation is for needs specific to your project; forking and disabling checks are worse on every axis."
```

```mistakes
- **Forking a dependency to add one field.** You inherit a divergent copy and a merge conflict on every upstream release. Augment the type in your own code instead.
- **Augmenting what is really your own concept.** If the addition is your model, not a gap in theirs, a wrapper type keeps it in your namespace and leaves the dependency clean.
- **Making the augmentation required, not optional.** A required member breaks every existing use of the type. Add new members as optional (`?`) unless you truly control every call site.
- **Leaving an augmentation undocumented.** A surfaced member from nowhere is a mystery to the next reader. Note the dependency, the version, and the reason in one named file.
```

## Practice

```task
id: wa-augment-not-fork
title: Add a field to a type you do not own
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/lib`. Write `lib.ts` (the "dependency") exporting `interface Widget { id: string }` and `function describe(w: Widget): string { return w.id }`. Then `use.ts` that augments `./lib` to add an optional `label?: string` to `Widget`, builds one widget **with** a label and one **without**, and prints each `describe(...)` result.

  The output must be exactly:

  ```
  w1
  w2
  ```
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/lib
hints:
  - 'In `use.ts`: `declare module "./lib" { interface Widget { label?: string } }`.'
  - 'Make `label` optional with `?` so the widget without a label still type-checks.'
  - 'Run with `tsx use.ts`.'
checks:
  - name: Both widgets describe cleanly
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
  Still in `~/lab/declaration-merging-and-augmentation/lib`, write `gap.ts` that imports `Widget` from `./lib`, builds `const w: Widget = { id: "w3", label: "x" }` **without** any augmentation in the file, and confirm the compiler rejects the extra `label` with `TS2353`.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/lib
hints:
  - 'Do not add a `declare module` block in this file.'
  - 'Put an extra `label` on the object literal so the excess-property check fires.'
  - '`tsc --noEmit gap.ts` reports `TS2353` naming `label`.'
checks:
  - name: The missing field is an excess-property error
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
