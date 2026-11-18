---
id: typed-names-and-paths
title: "Typed names and paths"
summary: "Template literal types are most useful when the strings they describe are names that your program already depends on, such as the event name `\"user:created\"`, the handler name `\"onClick\"` or the config path `\"db.host\"`. When you put a union of literals into a template, often a `keyof` of some type, you get a type that accepts the valid names and rejects typos. This lesson builds event names from two unions, handler names from an object's keys with `Capitalize` and dotted paths into a nested object, and it reads each generated union from the compiler."
minutes: 24
objectives:
  - "Build a union of event names by interpolating two literal unions"
  - "Generate handler names from an object's keys with `keyof` and `Capitalize`"
  - "Build dotted path names into a nested object type"
  - "Reject an invalid name with a compile error instead of a runtime bug"
  - "Read the generated name union out of an assignability error"
sources:
  - title: "TypeScript Handbook: Template Literal Types"
    url: https://www.typescriptlang.org/docs/handbook/2/template-literal-types.html
  - title: "TypeScript Handbook: Keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
resources:
  - title: "MDN: EventTarget.addEventListener"
    url: https://developer.mozilla.org/en-US/docs/Web/API/EventTarget/addEventListener
    kind: docs
    note: "The runtime API whose string event names a template literal type can pin down. Typing the name argument against a generated union turns a typo into a compile error."
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
    kind: reference
    note: "`keyof T` and `T[K]` reach the keys and nested members of an object type, which are the parts that path names are built from. This lesson puts them into templates."
---

## Event names from two unions

An event name is often a pair: a subject and a verb, joined by a separator. If both parts are small unions of literals, a template literal type builds exactly the valid combinations and nothing else.

```console runnable
$ cd ~/lab/template-literal-types

$ cat > events.ts <<'EOF'
type Subject = "user" | "post"
type Verb = "created" | "deleted"
type EventName = `${Subject}:${Verb}`
const ok: EventName = "user:created"
const bad: EventName = "user:updated"
EOF

$ tsc --noEmit events.ts
events.ts(5,7): error TS2322: Type '"user:updated"' is not assignable to type '"post:created" | "post:deleted" | "user:created" | "user:deleted"'.
```

`"user:created"` is one of the four valid names, so it passes. `"user:updated"` is not, because there is no `updated` verb, so `TS2322` catches the typo and lists every name that would be valid. A plain `string` type for an event name accepts any text. This type accepts only the four real events, so the mistake is caught at compile time and does not become an event that nothing ever fires.

```quiz
id: tlt-names-reject
question: "Why use `` `${Subject}:${Verb}` `` for an event name instead of `string`?"
options:
  - text: "It accepts only the valid subject-verb combinations and rejects typos at compile time"
    correct: true
  - "It makes the event fire faster at runtime"
  - "It converts the event name to lowercase automatically"
  - "There is no difference, because both accept the same values"
explain: "The template literal type is the exact union of valid names. A misspelled or nonexistent name fails to match and raises a compile error, where `string` would silently accept it and the bug would surface only at runtime."
```

## Handler names from keys

A common task is to turn an object's keys into handler names, such as `click` into `onClick`. You read the keys with `keyof`, keep only the string keys with `& string`, capitalize each one and put `on` in front:

```console runnable
$ cat > handlers.ts <<'EOF'
type Events = { click: void; focus: void }
type HandlerName = `on${Capitalize<string & keyof Events>}`
const h: HandlerName = "x"
EOF

$ tsc --noEmit handlers.ts
handlers.ts(3,7): error TS2322: Type '"x"' is not assignable to type '"onClick" | "onFocus"'.
```

`keyof Events` is `"click" | "focus"`, and `string & keyof Events` keeps its string members. `Capitalize` turns them into `"Click" | "Focus"`, and the `on` prefix gives `"onClick" | "onFocus"`. The transform applies to each member of the union, so every key gives one handler name.

Every key of `Events` is a string, so here `& string` changes nothing, and the type compiles without it. It matters when a key is not a string. `Capitalize` accepts only strings, so a numeric key fails with `TS2344`, and so does `keyof T` for a generic `T`, which is `string | number | symbol`. Intersecting with `string` first keeps the template valid for any object type.

## Dotted paths into a nested object

The same idea reaches into nested objects. If you know a config's top-level key and the keys beneath it, a template builds the dotted path names that address each leaf:

```console runnable
$ cat > paths.ts <<'EOF'
type Config = { db: { host: string; port: number }; cache: { ttl: number } }
type DbKey = keyof Config["db"] & string
type DbPath = `db.${DbKey}`
const p: DbPath = "x"
EOF

$ tsc --noEmit paths.ts
paths.ts(4,7): error TS2322: Type '"x"' is not assignable to type '"db.host" | "db.port"'.
```

`Config["db"]` is the nested type `{ host: string; port: number }`. Its `keyof` is `"host" | "port"`, and `` `db.${DbKey}` `` puts the branch name in front, which gives `"db.host" | "db.port"`. These are the exact strings that address the two leaves under `db`. A path type that walks every level of any object needs recursion. [[recursive-and-variadic-types]] covers recursive types. The one-level version here is already enough to type a config lookup and to reject `"db.hostname"` before it ships.

```quiz
id: tlt-names-keyof
question: "What does `` `on${Capitalize<string & keyof { save: 0; load: 0 }>}` `` resolve to?"
options:
  - text: "`\"onSave\" | \"onLoad\"`, with each key capitalized and prefixed"
    correct: true
  - "`\"onSaveLoad\"`, because the keys are joined together"
  - "`\"onsave\" | \"onload\"`, because the keys stay lowercase"
  - "`string`, because keys cannot be transformed"
explain: "`keyof` gives the union `\"save\" | \"load\"`, `& string` keeps the string members, `Capitalize` upper-cases the first letter of each, and the `on` prefix applies to each member of the union, which gives `\"onSave\" | \"onLoad\"`."
```

```mistakes
- **Dropping the `& string` on `keyof T`.** For a generic `T`, `keyof T` is `string | number | symbol`. `Capitalize` accepts only strings, and a template placeholder rejects `symbol`, so intersect with `string` first.
- **Writing the name union by hand.** A hand-written `"onClick" | "onFocus"` drifts out of sync as soon as a key changes. Derive it from `keyof` so that it follows the keys.
- **Expecting a one-level path type to recurse.** `` `db.${DbKey}` `` reaches one level. Walking an object of any depth needs a recursive type.
- **Typing an event name as `string`.** A `string` accepts any name, typos included. The template literal type exists to reject a name that is not one of the real events.
```

## Practice

```task
id: tlt-css-var
title: Type a CSS custom-property name
goal: |
  Work in `~/lab/template-literal-types`. Write `cssvar.ts` with `type Token = "color" | "space"` and `` type CssVar = `--${Token}` ``, the type of a CSS variable name. Reveal it with `const probe: CssVar = "x"`.

  Run `tsc --noEmit cssvar.ts` and confirm that the generated union contains both `--color` and `--space`:

  ```
  cssvar.ts(3,7): error TS2322: Type '"x"' is not assignable to type '"--color" | "--space"'.
  ```
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'The pattern is the literal `--` followed by the `${Token}` union.'
  - 'Assign a value that does not match to force the union into the error.'
  - 'Each token becomes a `--`-prefixed name.'
checks:
  - name: Both prefixed names appear
    run: cd /home/learner/lab/template-literal-types && tsc --noEmit cssvar.ts 2>&1 | grep -q -- '--color' && tsc --noEmit cssvar.ts 2>&1 | grep -q -- '--space' && echo ok
    expect: ok
solution: |
  cd ~/lab/template-literal-types
  cat > cssvar.ts <<'EOF'
  type Token = "color" | "space"
  type CssVar = `--${Token}`
  const probe: CssVar = "x"
  EOF
  tsc --noEmit cssvar.ts
```

```task
id: tlt-handler-union
title: Generate handler names from keys
goal: |
  Still in `~/lab/template-literal-types`, write `on.ts` with `type Widget = { open: void; close: void }` and `` type On = `on${Capitalize<string & keyof Widget>}` ``. Reveal it with `const probe: On = "x"`.

  Run `tsc --noEmit on.ts` and confirm that the generated union holds `"onOpen"` and `"onClose"`:

  ```
  on.ts(3,7): error TS2322: Type '"x"' is not assignable to type '"onClose" | "onOpen"'.
  ```
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'Read the keys with `keyof Widget` and keep the string keys with `& string`.'
  - '`Capitalize` upper-cases the first letter, and the `on` prefix goes in front.'
  - 'The transform applies to each of the two keys.'
checks:
  - name: Both handler names are generated
    run: cd /home/learner/lab/template-literal-types && tsc --noEmit on.ts 2>&1 | grep -q 'onOpen' && tsc --noEmit on.ts 2>&1 | grep -q 'onClose' && echo ok
    expect: ok
solution: |
  cd ~/lab/template-literal-types
  cat > on.ts <<'EOF'
  type Widget = { open: void; close: void }
  type On = `on${Capitalize<string & keyof Widget>}`
  const probe: On = "x"
  EOF
  tsc --noEmit on.ts
```
