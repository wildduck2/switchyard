---
id: typed-names-and-paths
title: "Typed names and paths"
summary: "Template literal types shine when the strings they describe are *names* your program already cares about: event names like `\"user:created\"`, handler names like `\"onClick\"`, config paths like `\"db.host\"`. By interpolating a union of literals — often `keyof` some type — into a template, you get a type that accepts exactly the valid names and rejects the typos. This lesson builds event names from two unions, handler names from an object's keys with `Capitalize`, and dotted paths into a nested object, reading each generated union out of the compiler."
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
    note: "`keyof T` and `T[K]` are how you reach an object type's keys and nested members — the raw material for building path names. This lesson feeds them into templates."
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

`"user:created"` is one of the four valid names, so it passes. `"user:updated"` is not — there is no `updated` verb — so `TS2322` catches the typo and lists every name that *would* be valid. A plain `string` type for an event name accepts any garbage; this type accepts only the four real events, and the mistake is caught at compile time instead of being an event nobody ever fires.

```quiz
id: tlt-names-reject
question: "Why use `` `${Subject}:${Verb}` `` for an event name instead of `string`?"
options:
  - text: "It accepts only the valid subject-verb combinations and rejects typos at compile time"
    correct: true
  - "It makes the event fire faster at runtime"
  - "It converts the event name to lowercase automatically"
  - "There is no difference; both accept the same values"
explain: "The template literal type is the exact union of valid names. A misspelled or nonexistent name fails to match and raises a compile error, where `string` would silently accept it and the bug would surface only at runtime."
```

## Handler names from keys

A very common move is turning an object's keys into handler names — `click` into `onClick`. You read the keys with `keyof`, narrow them to strings with `& string` (keys can also be numbers or symbols), capitalize each, and prefix `on`:

```console runnable
$ cat > handlers.ts <<'EOF'
type Events = { click: void; focus: void }
type HandlerName = `on${Capitalize<string & keyof Events>}`
const h: HandlerName = "x"
EOF

$ tsc --noEmit handlers.ts
handlers.ts(3,7): error TS2322: Type '"x"' is not assignable to type '"onClick" | "onFocus"'.
```

`keyof Events` is `"click" | "focus"`; `string & keyof Events` keeps the string members; `Capitalize` lifts each to `"Click" | "Focus"`; and the `on` prefix gives `"onClick" | "onFocus"`. The transform distributes over the union automatically — one member in, one member out, for every key. The `& string` is not optional padding: `Capitalize` needs a string, and without the intersection a numeric or symbol key would break the template.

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

`Config["db"]` is the nested type `{ host: string; port: number }`; `keyof` it gives `"host" | "port"`; and `` `db.${DbKey}` `` prefixes the branch, producing `"db.host" | "db.port"`. These are the exact strings that address the two leaves under `db`. A full recursive path type that walks every level of any object is more involved — it belongs with the recursive types later in the course — but the one-level version here is already enough to type a config lookup and reject `"db.hostname"` before it ships.

```quiz
id: tlt-names-keyof
question: "What does `` `on${Capitalize<string & keyof { save: 0; load: 0 }>}` `` resolve to?"
options:
  - text: "`\"onSave\" | \"onLoad\"` — each key capitalized and prefixed"
    correct: true
  - "`\"onSaveLoad\"` — the keys joined together"
  - "`\"onsave\" | \"onload\"` — lowercased"
  - "`string` — keys cannot be transformed"
explain: "`keyof` gives the union `\"save\" | \"load\"`, `& string` keeps the string members, `Capitalize` upper-cases each first letter, and the `on` prefix distributes over the union, yielding `\"onSave\" | \"onLoad\"`."
```

```mistakes
- **Dropping the `& string` on `keyof T`.** Keys can be `string | number | symbol`. `Capitalize` and template interpolation want strings, so intersect with `string` first or the template breaks.
- **Hand-writing the name union.** Writing `\"onClick\" | \"onFocus\"` by hand drifts out of sync the moment a key changes. Derive it from `keyof` so it updates itself.
- **Expecting a one-level path type to recurse.** `` `db.${DbKey}` `` reaches one level. Walking an arbitrarily nested object needs a recursive type, covered later.
- **Typing an event name as `string`.** That throws away the whole benefit. The point of the template literal type is to reject the name that is not real.
```

## Practice

```task
id: tlt-css-var
title: Type a CSS custom-property name
goal: |
  Work in `~/lab/template-literal-types`. Write `cssvar.ts` with `type Token = "color" | "space"` and `type CssVar = ` `` `--${Token}` `` `` — the type of a CSS variable name. Reveal it with `const probe: CssVar = "x"`.

  Run `tsc --noEmit cssvar.ts` and confirm the generated union contains both `--color` and `--space`.
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'The pattern is the literal `--` followed by the `${Token}` union.'
  - 'Assign a non-matching value to force the union into the error.'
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
  Still in `~/lab/template-literal-types`, write `on.ts` with `type Widget = { open: void; close: void }` and `type On = ` `` `on${Capitalize<string & keyof Widget>}` `` ``. Reveal it with `const probe: On = "x"`.

  Run `tsc --noEmit on.ts` and confirm the generated union is `"onOpen" | "onClose"`.
setup: |
  mkdir -p /home/learner/lab/template-literal-types
hints:
  - 'Read the keys with `keyof Widget`, keep strings with `& string`.'
  - '`Capitalize` upper-cases the first letter; the `on` prefix leads.'
  - 'The transform distributes over the two keys.'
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
