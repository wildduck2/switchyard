---
id: merging-pitfalls
title: "Merging pitfalls"
summary: "Declaration merging is quiet by design — two interfaces of the same name combine with no warning — and that quiet is exactly what makes it dangerous when you did not mean it: a far-off declaration can add a required member you never see until a use site fails. This lesson walks the four traps: the accidental silent merge, the conflicting-member-type `TS2717`, the interface-versus-alias collision `TS2300`, and the global augmentation that leaks further than you intended, with the habits that keep merging local and deliberate."
minutes: 25
objectives:
  - "Recognize an accidental merge, where a far-off declaration adds a required member"
  - "Read the `TS2717` raised when merged members disagree on type"
  - "Explain why an interface and a type alias of the same name collide (`TS2300`)"
  - "Keep a global augmentation from leaking across a whole project"
  - "Adopt habits that make every merge deliberate and local"
sources:
  - title: "TypeScript Handbook: Declaration Merging"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html
  - title: "TypeScript Handbook: Declaration Merging — Disallowed Merges"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#merging-namespaces-with-classes-functions-and-enums
  - title: "TypeScript Error Reference: TS2717"
    url: https://www.typescriptlang.org/docs/handbook/declaration-merging.html#merging-interfaces
resources:
  - title: "TypeScript Handbook: Modules — Augmentations"
    url: https://www.typescriptlang.org/docs/handbook/modules/reference.html#augmentations
    kind: docs
    note: "How an augmentation attaches to a module, and the boundary it must stay inside — the reference for keeping a global augmentation from leaking further than one named file."
  - title: "TypeScript Handbook: Do's and Don'ts — Types"
    url: https://www.typescriptlang.org/docs/handbook/declaration-files/do-s-and-don-ts.html
    kind: reference
    note: "Guidance on keeping public types predictable — the backdrop for keeping augmentations narrow and documented rather than sprawling."
---

## The quiet trap: an accidental merge

Every good thing about interface merging is also its hazard. Two interfaces of the same name combine *silently* — no warning at either declaration — which is perfect when the standard library assembles `Window`, and a trap when two parts of your own code happen to pick the same name. The second declaration can add a **required** member, and nothing tells you until a value fails somewhere far away:

```console runnable
$ mkdir -p ~/lab/declaration-merging-and-augmentation/pitfalls

$ cd ~/lab/declaration-merging-and-augmentation/pitfalls

$ cat > accidental.ts <<'EOF'
interface Settings {
  timeout: number
}

// ... much later, or in another file compiled together ...

interface Settings {
  retries: number
}

const s: Settings = { timeout: 30 }
console.log(s.timeout)
EOF

$ tsc --noEmit accidental.ts
accidental.ts(11,7): error TS2741: Property 'retries' is missing in type '{ timeout: number; }' but required in type 'Settings'.
```

The two `interface Settings` blocks merged without complaint. The error lands at line 11 — the *use* site — naming a `retries` member you may not even know exists, because it was added by a declaration elsewhere. When an interface sprouts a required member you never wrote next to it, suspect an accidental merge: search the project for every declaration of that name. Giving public interfaces distinctive names, and not re-using a short one like `Options` or `Config`, is the cheapest defence.

```quiz
id: mp-accidental
question: "An interface suddenly requires a member you never added where you defined it. What is the likely cause?"
options:
  - text: "Another declaration of the same interface name merged in a required member"
    correct: true
  - "A compiler bug"
  - "The member was always there but hidden"
  - "`strict` mode injected it"
explain: "Same-name interfaces merge silently. A second declaration — possibly in another file compiled together — can add a required member, and the error surfaces at a use site, not at either declaration."
```

## Conflicting member types: TS2717

Merging combines members, but it will not reconcile two members that *disagree*. If the same property is declared with two different types across declarations, that is not a merge — it is a contradiction, and the compiler rejects it:

```console runnable
$ cat > conflict.ts <<'EOF'
interface Box {
  size: number
}
interface Box {
  size: string
}
export {}
EOF

$ tsc --noEmit conflict.ts
conflict.ts(5,3): error TS2717: Subsequent property declarations must have the same type.  Property 'size' must be of type 'number', but here has type 'string'.
```

`TS2717` is the rule stated as an error: a property shared across merged declarations must have *one* type everywhere. Method members are the exception — same-named methods with different signatures merge into an overload set — but a plain property like `size` must agree. This is most likely to bite when you augment a library type and guess the wrong type for a property it already declares.

## Interface versus alias: TS2300

Merging is a privilege of matching declaration *kinds*. Two interfaces merge; an interface and a `type` alias of the same name do not — they collide, because an alias is a closed definition that cannot be reopened:

```console runnable
$ cat > mixedkind.ts <<'EOF'
interface Config {
  debug: boolean
}
type Config = {
  verbose: boolean
}
export {}
EOF

$ tsc --noEmit mixedkind.ts
mixedkind.ts(1,11): error TS2300: Duplicate identifier 'Config'.
mixedkind.ts(4,6): error TS2300: Duplicate identifier 'Config'.
```

`TS2300` flags both lines. If you want a type that others can merge into or augment, it must be an `interface` from the start — switching a public `type` to an `interface` later is a breaking change for anyone who assumed it could not be reopened. Pick the interface when extensibility matters, and the alias when you want the name locked.

```quiz
id: mp-kinds
question: "Why do `interface Config` and `type Config` in the same scope produce `TS2300`?"
options:
  - text: "Merging requires matching declaration kinds; an interface and a type alias are different kinds, so the names collide"
    correct: true
  - "A type alias cannot describe an object"
  - "`Config` is a reserved name"
  - "They would merge if both used `strict`"
explain: "Only same-kind declarations merge — two interfaces, or a namespace with a value. An interface and a type alias are different kinds, so a shared name is a duplicate identifier rather than a merge."
```

## Keeping a global augmentation local

A `declare global` block is powerful precisely because it leaks everywhere — and that reach is the last pitfall. An augmentation added for one module becomes visible to the *entire* program, so a method you meant for internal use shows up on every array in every file, and a `globalThis` variable you typed as always-present may actually be undefined in code that runs before your assignment. Two habits keep it contained: put each global augmentation in a single, clearly named file (`globals.d.ts` or similar) so there is one place to find it, and prefer a plain function or an explicitly passed value over a global whenever the convenience is not worth the reach. And remember the rule from the last lesson — a `declare global` must live in a module, or it is `TS2669` — which at least forces the block into a file you chose on purpose.

```mistakes
- **Re-using a short interface name like `Options` or `Config`.** Two of them merge silently. Name public interfaces distinctively, and suspect a merge when a required member appears from nowhere.
- **Guessing a property's type when augmenting.** Declare a property with a type that disagrees with the original and you get `TS2717`, not a merge. Match the existing type exactly.
- **Expecting an interface and a type alias to merge.** They collide with `TS2300`. Choose `interface` up front when a type must stay open to augmentation.
- **Scattering `declare global` blocks across many files.** The reach is project-wide; the blocks should not be. Keep global augmentations in one named file and prefer non-global alternatives.
```

## Practice

```task
id: mp-conflict
title: Trigger a conflicting-merge error
goal: |
  Work in `~/lab/declaration-merging-and-augmentation/trap`. Write `clash.ts` with two `interface Record2` declarations that both declare a property `id` — the first as `number`, the second as `string` — so they conflict. Confirm `tsc --noEmit clash.ts` reports `TS2717`.
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/trap
hints:
  - 'Declare `interface Record2 { id: number }` and separately `interface Record2 { id: string }`.'
  - 'Add `export {}` so the file is a module.'
  - '`tsc --noEmit clash.ts` reports `TS2717` on the second `id`.'
checks:
  - name: The conflicting merge is reported
    run: cd /home/learner/lab/declaration-merging-and-augmentation/trap && tsc --noEmit clash.ts 2>&1 | grep -q "TS2717" && echo caught
    expect: caught
  - name: The error is about the id property
    run: cd /home/learner/lab/declaration-merging-and-augmentation/trap && tsc --noEmit clash.ts 2>&1 | grep -q "Property 'id'" && echo yes
    expect: yes
solution: |
  cd ~/lab/declaration-merging-and-augmentation/trap
  cat > clash.ts <<'EOF'
  interface Record2 {
    id: number
  }
  interface Record2 {
    id: string
  }
  export {}
  EOF
  tsc --noEmit clash.ts
```

```task
id: mp-kind-collision
title: Watch an interface and an alias collide
goal: |
  Still in `~/lab/declaration-merging-and-augmentation/trap`, write `collide.ts` with `interface Shape { sides: number }` and a `type Shape = { color: string }` of the same name. Confirm `tsc --noEmit collide.ts` reports `TS2300` (duplicate identifier).
setup: |
  mkdir -p /home/learner/lab/declaration-merging-and-augmentation/trap
hints:
  - 'Declare both an `interface Shape` and a `type Shape` in the same file.'
  - 'Add `export {}` so the file is a module.'
  - '`tsc --noEmit collide.ts` reports `TS2300` twice, once per declaration.'
checks:
  - name: The collision is a duplicate identifier
    run: cd /home/learner/lab/declaration-merging-and-augmentation/trap && tsc --noEmit collide.ts 2>&1 | grep -q "TS2300" && echo caught
    expect: caught
  - name: The duplicate identifier is Shape
    run: cd /home/learner/lab/declaration-merging-and-augmentation/trap && tsc --noEmit collide.ts 2>&1 | grep -q "Duplicate identifier 'Shape'" && echo yes
    expect: yes
solution: |
  cd ~/lab/declaration-merging-and-augmentation/trap
  cat > collide.ts <<'EOF'
  interface Shape {
    sides: number
  }
  type Shape = {
    color: string
  }
  export {}
  EOF
  tsc --noEmit collide.ts
```
