---
id: the-strict-family
title: "The strict family"
summary: "`strict` is one switch that turns on a whole family of checks at once — `noImplicitAny`, `strictNullChecks`, `strictPropertyInitialization`, and several more — and it is the single most important line in a `tsconfig.json`. This lesson compiles one file with `strict` off and then on to watch the errors appear, traces each error back to the family member that raised it, and explains why every new project should start with `strict: true` rather than switch the members on one at a time."
minutes: 28
objectives:
  - "Explain that `strict` is an umbrella that enables a family of flags"
  - "See `noImplicitAny` raise `TS7006` on an un-annotated parameter"
  - "See `strictNullChecks` raise `TS2322` on a possibly-`undefined` value"
  - "See `strictPropertyInitialization` raise `TS2564` on an uninitialized field"
  - "Know the members of the family and why to enable them together"
sources:
  - title: "TypeScript tsconfig reference: strict"
    url: https://www.typescriptlang.org/tsconfig/#strict
  - title: "TypeScript tsconfig reference: strictNullChecks"
    url: https://www.typescriptlang.org/tsconfig/#strictNullChecks
  - title: "TypeScript Handbook: The strict family"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
---

## One switch, a family of checks

`strict` is a single boolean, but setting it to `true` turns on a group of related checks all at once. Each of those checks has its own name and its own flag, and `strict` is shorthand for "enable the whole set." The set grows over time — a new TypeScript release can add a member — so `strict: true` also means "keep up with the strongest default checking the compiler offers." For a new project this is the one setting you should never leave off.

The way to understand the family is to watch it switch on. Here is a file with two ordinary-looking mistakes in it — a function whose parameter has no type, and a function that returns the result of `.find()` without handling the case where nothing is found:

```console runnable
$ mkdir -p ~/lab/tsconfig-in-depth/strict

$ cd ~/lab/tsconfig-in-depth/strict

$ cat > code.ts <<'EOF'
function identity(value) {
  return value
}

function first(items: string[]): string {
  const found = items.find((s) => s.length > 3)
  return found
}

console.log(identity(1), first(["duck"]))
EOF
```

## With strict off, both slip through

Compile it with `strict: false` and the compiler says nothing. Both mistakes are invisible:

```console runnable
$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "strict": false, "noEmit": true }, "files": ["code.ts"] }
EOF

$ tsc

$ echo "exit $?"
exit 0
```

`value` was silently given the type `any`, so nothing about it is checked. And `.find()` returns `string | undefined` — it returns `undefined` when no element matches — but with the null checks off, the compiler lets you treat that `undefined` as a plain `string` and return it. The program would compile, ship, and then throw at runtime the first time `first` is handed a list with no long word in it. These are exactly the bugs `strict` exists to catch.

## With strict on, both surface

Change one word — `false` to `true` — and recompile. Two errors appear, one per mistake:

```console runnable
$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "strict": true, "noEmit": true }, "files": ["code.ts"] }
EOF

$ tsc
code.ts(1,19): error TS7006: Parameter 'value' implicitly has an 'any' type.
code.ts(7,3): error TS2322: Type 'string | undefined' is not assignable to type 'string'.
  Type 'undefined' is not assignable to type 'string'.
```

Two different family members raised these:

- **`noImplicitAny`** raised `TS7006`. A parameter with no annotation would default to `any`, and this flag forbids that silent `any` — you must either annotate `value` or let it be inferred from a real context. The "implicitly has an `any` type" wording is its signature.
- **`strictNullChecks`** raised `TS2322`. With it on, `undefined` is a real, separate value in the type system, so `.find()`'s return type is `string | undefined` and you cannot return that where a `string` is promised. The nested second line — `Type 'undefined' is not assignable to type 'string'` — points at exactly which part of the union is the problem.

Both bugs were always there. `strict` is the difference between the compiler telling you now and your users telling you later.

```quiz
id: strict-two-members
question: "You flip `strict` from `false` to `true` and get both `TS7006` (implicit any) and `TS2322` (string | undefined not assignable to string). What does this show about `strict`?"
options:
  - text: "`strict` is an umbrella: it enabled several checks at once, here `noImplicitAny` and `strictNullChecks`, each catching a different latent bug"
    correct: true
  - "`strict` is a single check that happened to fire twice"
  - "The errors are unrelated to `strict` and would appear either way"
  - "`strict` only controls `noImplicitAny`; the second error is a coincidence"
explain: "`strict` turns on a family of flags together. `noImplicitAny` caught the un-annotated parameter; `strictNullChecks` caught the unhandled `undefined`. Different members, different errors, one switch."
```

## strictPropertyInitialization, another member

The family has more members than those two. Here is a third, caught by `strictPropertyInitialization`: a class declares a field but never gives it a value, so reading it would hand you `undefined` where the type promises a `string`.

```console runnable
$ cat > user.ts <<'EOF'
class User {
  name: string
  greet() {
    return "hi " + this.name
  }
}
console.log(new User().greet())
EOF

$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "strict": true, "noEmit": true }, "files": ["user.ts"] }
EOF

$ tsc
user.ts(2,3): error TS2564: Property 'name' has no initializer and is not definitely assigned in the constructor.
```

`TS2564` says the field has no initializer and the constructor never assigns it, so the compiler cannot promise it is really a `string` by the time anyone reads it. The fix is to initialize it (`name = ""`), assign it in a constructor, or — if you truly set it elsewhere — mark it with the definite-assignment `!`. This is the same lesson as the other two: a value that might not be there, caught before it reaches production.

## The members, and why together

`strict: true` currently enables this set (and may add to it in a future release):

```text
noImplicitAny                 parameters and more cannot silently become any
strictNullChecks              null and undefined are their own types
strictFunctionTypes           function parameter types checked more soundly
strictBindCallApply           bind/call/apply are type-checked
strictPropertyInitialization  class fields must be assigned
noImplicitThis                this cannot silently be any
useUnknownInCatchVariables    catch (e) gives e the type unknown, not any
alwaysStrict                  emit "use strict" and parse in strict mode
```

You could enable these one at a time, and a large old codebase migrating to TypeScript sometimes does, turning members on as it fixes the errors each reveals. But for anything new, set `strict: true` and leave it. Turning the members on individually means every file you write under the weaker setting bakes in assumptions — unchecked `null`, implicit `any` — that you will have to unpick later. The checks are cheapest to satisfy while the code is being written, not bolted on afterward.

```quiz
id: strict-why-together
question: "Why does the course recommend `strict: true` from the start of a new project rather than enabling the family members one by one later?"
options:
  - text: "Code written under weaker settings bakes in unchecked assumptions that are expensive to unpick later; the checks are cheapest to satisfy as you write"
    correct: true
  - "Enabling members individually is not supported"
  - "`strict: true` compiles faster than individual flags"
  - "The individual flags produce different, weaker errors"
explain: "Each member can be set on its own, and migrations sometimes do that gradually. But new code written without the checks accumulates `null` and `any` assumptions that cost more to fix later than to satisfy up front."
```

```mistakes
- **Leaving `strict` off to make errors go away.** The errors are real bugs. Turning `strict` off hides them; it does not fix them. Annotate the parameter, handle the `undefined`, initialize the field.
- **Thinking `strict` is one check.** It is a family. An error that mentions implicit `any`, `null`/`undefined`, or an uninitialized property comes from a specific member, and the reference names which flag each one is.
- **Enabling members piecemeal in a new project.** Start at `strict: true`. Gradual adoption is a migration tactic for existing code, not a starting point.
- **Using `!` to silence `TS2564` without actually assigning the field.** The definite-assignment `!` is a promise you keep elsewhere. If you do not in fact assign it, you have only moved the `undefined` bug past the compiler.
```

## Practice

```task
id: strict-flip-on
title: Turn strict on and read the family's errors
goal: |
  Work in `~/lab/tsconfig-in-depth/strict-task`. A `data.ts` has an un-annotated
  parameter and returns a possibly-`undefined` value. A `tsconfig.json` currently
  has `"strict": false`, so it compiles clean. Change it to `"strict": true` and
  recompile — the compiler should now report the implicit-`any` error.

  Running `tsc` should print a line containing:

  ```
  error TS7006
  ```
folder: /home/learner/lab/tsconfig-in-depth/strict-task
setup: |
  mkdir -p /home/learner/lab/tsconfig-in-depth/strict-task
  cat > /home/learner/lab/tsconfig-in-depth/strict-task/data.ts <<'EOF'
  function wrap(value) {
    return [value]
  }
  console.log(wrap(3))
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/strict-task/tsconfig.json <<'EOF'
  { "compilerOptions": { "strict": false, "noEmit": true }, "files": ["data.ts"] }
  EOF
hints:
  - 'Edit the one word `false` to `true` in `tsconfig.json`.'
  - 'Run `tsc` with no arguments.'
  - '`strict` turns on `noImplicitAny`, which raises `TS7006` on `value`.'
checks:
  - name: strict is on and the implicit-any error fires
    run: cd /home/learner/lab/tsconfig-in-depth/strict-task && tsc 2>&1 | grep -q 'TS7006' && echo found
    expect: found
  - name: The config has strict true
    run: 'cd /home/learner/lab/tsconfig-in-depth/strict-task && grep -q ''"strict": true'' tsconfig.json && echo ok'
    expect: ok
solution: |
  cd ~/lab/tsconfig-in-depth/strict-task
  cat > tsconfig.json <<'EOF'
  { "compilerOptions": { "strict": true, "noEmit": true }, "files": ["data.ts"] }
  EOF
  tsc
```

```task
id: strict-fix-propinit
title: Fix an uninitialized field
goal: |
  Still in `~/lab/tsconfig-in-depth/strict-task`, a `account.ts` under
  `"strict": true` reports `TS2564` because its `id` field is never assigned.
  Fix the class so it compiles — give `id` an initializer (for example `id = ""`)
  or assign it in a constructor.

  After your fix, compiling should print:

  ```
  clean
  ```
folder: /home/learner/lab/tsconfig-in-depth/strict-task
setup: |
  mkdir -p /home/learner/lab/tsconfig-in-depth/strict-task
  cat > /home/learner/lab/tsconfig-in-depth/strict-task/account.ts <<'EOF'
  class Account {
    id: string
    label() {
      return "acct:" + this.id
    }
  }
  console.log(new Account().label())
  EOF
  cat > /home/learner/lab/tsconfig-in-depth/strict-task/strict2.json <<'EOF'
  { "compilerOptions": { "strict": true, "noEmit": true }, "files": ["account.ts"] }
  EOF
hints:
  - '`TS2564` means the field has no initializer and no constructor assigns it.'
  - 'The smallest fix is `id = ""` on the field declaration.'
  - 'Compile with `tsc -p strict2.json`.'
checks:
  - name: The fixed class compiles cleanly
    run: cd /home/learner/lab/tsconfig-in-depth/strict-task && tsc -p strict2.json && echo clean
    expect: clean
solution: |
  cd ~/lab/tsconfig-in-depth/strict-task
  cat > account.ts <<'EOF'
  class Account {
    id = ""
    label() {
      return "acct:" + this.id
    }
  }
  console.log(new Account().label())
  EOF
  tsc -p strict2.json && echo clean
```
