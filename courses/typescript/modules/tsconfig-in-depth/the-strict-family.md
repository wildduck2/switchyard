---
id: the-strict-family
title: "The strict family"
summary: "`strict` is one switch that turns on a whole family of checks at once, such as `noImplicitAny`, `strictNullChecks` and `strictPropertyInitialization`, and it is the most important line in a `tsconfig.json`. This lesson compiles one file with `strict` off and then on to watch the errors appear, and it traces each error back to the family member that raised it. It also explains why every new project should start with `strict: true` rather than switch the members on one at a time."
minutes: 28
objectives:
  - "Explain that `strict` is an umbrella that enables a family of flags"
  - "See `noImplicitAny` raise `TS7006` on a parameter with no annotation"
  - "See `strictNullChecks` raise `TS2322` on a value that may be `undefined`"
  - "See `strictPropertyInitialization` raise `TS2564` on an uninitialized field"
  - "Know the members of the family and why to enable them together"
sources:
  - title: "TSConfig Reference: strict"
    url: https://www.typescriptlang.org/tsconfig/#strict
  - title: "TSConfig Reference: strictNullChecks"
    url: https://www.typescriptlang.org/tsconfig/#strictNullChecks
  - title: "TypeScript Handbook: Compiler Options"
    url: https://www.typescriptlang.org/docs/handbook/compiler-options.html
---

## One switch, a family of checks

`strict` is a single boolean, but setting it to `true` turns on a group of related checks at once. Each of those checks has its own name and its own flag, and `strict` is shorthand for the whole set. The set grows over time, because a new TypeScript release can add a member, so `strict: true` also keeps you up to date with the strongest checking that the compiler offers. For a new project, this is the one setting that you should never leave off.

Since TypeScript 6, `strict` is on by default, so a config that does not mention it gets the whole family. Projects still write `"strict": true`, so that the setting is visible in the config, and the examples below set it to `false` and back to show what it does.

The way to understand the family is to watch it switch on. Here is a file with two ordinary mistakes in it. One function has a parameter with no type, and another returns the result of `.find()` without handling the case where nothing is found:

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

These commands print nothing. Compile the file with `strict: false`, and the compiler says nothing. Both mistakes are invisible:

```console runnable
$ cat > tsconfig.json <<'EOF'
{ "compilerOptions": { "strict": false, "noEmit": true }, "files": ["code.ts"] }
EOF

$ tsc

$ echo "exit $?"
exit 0
```

`tsc` prints nothing, and `echo` prints `exit 0`. `value` was given the type `any` without a word, so nothing about it is checked. `.find()` returns `string | undefined`, because it returns `undefined` when no element matches. With the null checks off, the compiler lets you treat that `undefined` as a plain `string` and return it. The program would compile and ship, and the first time `first` gets a list with no long word in it, it would return `undefined` to code that expects a string. These are the bugs that `strict` exists to catch.

## With strict on, both surface

Change one word, `false` to `true`, and compile again. Two errors appear, one for each mistake:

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

- `noImplicitAny` raised `TS7006` at `(1,19)`, the `value` parameter. A parameter with no annotation would default to `any`, and this flag forbids that hidden `any`. You must either annotate `value` or let it be inferred from a real context. The words "implicitly has an 'any' type" mark this flag.
- `strictNullChecks` raised `TS2322` at `(7,3)`, the start of `return found`. With it on, `undefined` is a separate value in the type system, so the return type of `.find()` is `string | undefined`, and you cannot return that where a `string` is promised. The indented second line, `Type 'undefined' is not assignable to type 'string'`, names the part of the union that is the problem.

Both bugs were always there. With `strict`, the compiler tells you now, instead of your users telling you later.

```quiz
id: strict-two-members
question: "You change `strict` from `false` to `true` and get both `TS7006`, the implicit `any` error, and `TS2322`, where `string | undefined` is not assignable to `string`. What does this show about `strict`?"
options:
  - text: "It is an umbrella, because it turned on several checks at once, here `noImplicitAny` and `strictNullChecks`"
    correct: true
  - "It is one check, because it happened to fire twice"
  - "Nothing, because the errors would appear either way"
  - "It controls only `noImplicitAny`, because the second error is a coincidence"
explain: "`strict` turns on a family of flags together. `noImplicitAny` caught the parameter with no annotation, and `strictNullChecks` caught the unhandled `undefined`. Different members raise different errors, all from one switch. With `strict: false`, neither error appeared."
```

## strictPropertyInitialization, another member

The family has more members than those two. Here is a third, caught by `strictPropertyInitialization`. A class declares a field but never gives it a value, so reading it would give you `undefined` where the type promises a `string`:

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

These commands print nothing until `tsc`. The position `(2,3)` points at `name` on line 2. `TS2564` says that the field has no initializer and that the constructor never assigns it, so the compiler cannot promise that it is a `string` by the time anyone reads it. The fix is to initialize it with `name = ""` or to assign it in a constructor. If something else sets it before anyone reads it, mark it with the definite assignment `!`. This is the same problem as the other two, a value that might not be there, caught before it reaches production.

## The members, and why together

`strict: true` currently enables this set, and a future release may add to it:

```text
noImplicitAny                 a missing type cannot implicitly become any
strictNullChecks              null and undefined are their own types
strictFunctionTypes           function parameters are checked more soundly
strictBindCallApply           bind, call and apply are type-checked
strictPropertyInitialization  class fields must be assigned
strictBuiltinIteratorReturn   built-in iterators return undefined, not any
noImplicitThis                this cannot implicitly be any
useUnknownInCatchVariables    catch (e) gives e the type unknown, not any
```

`alwaysStrict` used to be on this list. TypeScript 7 always parses in strict mode and emits `"use strict"` for scripts, whatever `strict` says, and `"alwaysStrict": false` is now a `TS5108` error.

You could enable these one at a time, and a large old codebase that is moving to TypeScript sometimes does, turning members on as it fixes the errors that each one reveals. But for anything new, set `strict: true` and leave it. If you turn the members on one by one, every file that you write under the weaker setting builds in assumptions, such as unchecked `null` and implicit `any`, that you will have to undo later. The checks are cheapest to satisfy while the code is being written, not added afterward.

```quiz
id: strict-why-together
question: "Why does the course recommend `strict: true` from the start of a new project rather than enabling the family members one by one later?"
options:
  - text: "Cost, because code written under weaker settings builds in assumptions that are expensive to undo later"
    correct: true
  - "Support, because enabling members one by one is not possible"
  - "Speed, because `strict: true` compiles faster than separate flags"
  - "Error quality, because the separate flags produce weaker errors"
explain: "Each member can be set on its own, and migrations sometimes do that gradually. But new code written without the checks collects `null` and `any` assumptions that cost more to fix later than to satisfy up front."
```

```mistakes
- **Leaving `strict` off to make errors go away.** The errors are real bugs. Turning `strict` off hides them and does not fix them. Annotate the parameter, handle the `undefined` and initialize the field.
- **Thinking that `strict` is one check.** It is a family. An error that mentions an implicit `any`, `null` or `undefined`, or an uninitialized property comes from a specific member, and the reference names the flag for each one.
- **Enabling members one at a time in a new project.** Start at `strict: true`. Gradual adoption is a migration tactic for existing code, not a starting point.
- **Using `!` to silence `TS2564` without assigning the field.** The definite assignment `!` is a promise that you keep somewhere else. If you never assign the field, you have only moved the `undefined` bug past the compiler.
```

## Practice

```task
id: strict-flip-on
title: Turn strict on and read the family's errors
goal: |
  Work in `~/lab/tsconfig-in-depth/strict-task`. A `data.ts` has a function
  with a parameter that has no type annotation. The `tsconfig.json` has
  `"strict": false`, so it compiles cleanly. Change it to `"strict": true`
  and compile again, and the compiler now reports the implicit `any` error.

  One check runs `tsc` and looks for `TS7006` in its output, which has a
  line containing:

  ```
  error TS7006
  ```

  Another looks for `"strict": true` in `tsconfig.json`.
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
  Work in `~/lab/tsconfig-in-depth/strict-task`. Under `"strict": true`, an
  `account.ts` reports `TS2564`, because its `id` field is never assigned.
  Fix the class so that it compiles. Give `id` an initializer, such as
  `id = ""`, or assign it in a constructor.

  One check runs `tsc -p strict2.json && echo clean`, which must print
  exactly:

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
  - '`TS2564` means that the field has no initializer and no constructor assigns it.'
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
