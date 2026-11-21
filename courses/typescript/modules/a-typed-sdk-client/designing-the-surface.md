---
id: designing-the-surface
title: "Designing the surface"
summary: "An SDK is the face that a service shows to the programmers who call it. The first decision, made before any `fetch` is written, is what that face looks like, meaning the methods, their arguments and the types that come back. This lesson compares a loose client, which takes an HTTP method and a URL string and returns `any`, with a designed surface of named, typed methods. A typo in a field passes through the first and is caught by the second. The lesson ends with the rule that the rest of the module serves, that the caller names an operation instead of building an HTTP request."
minutes: 22
objectives:
  - "Separate the surface of an SDK, the methods that a caller sees, from the transport underneath"
  - "See why a client that returns `any` pushes every error to runtime"
  - "Design named, typed methods whose arguments and results the compiler checks"
  - "Decide what the surface hides, such as URLs, HTTP methods, status codes and headers"
  - "Name the rule of the module, that operations are types and not strings"
sources:
  - title: "TypeScript Handbook: Object Types"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html
  - title: "TypeScript Handbook: More on Functions"
    url: https://www.typescriptlang.org/docs/handbook/2/functions.html
  - title: "MDN: Using the Fetch API"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Fetch_API/Using_Fetch
resources:
  - title: "MDN: Fetch API reference"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Fetch_API
    kind: reference
    note: "The transport that this module builds on. You design the surface first, and this is the machinery that it sits on."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The object and function types that the surface is written in. Keep it open while you shape the methods."
---

## The surface is the product

An *SDK*, a software development kit, is a library that wraps a remote service, so that the people who call it write ordinary typed code instead of building HTTP requests by hand. Almost all of its value is in its *surface*, the set of methods that a caller sees, the arguments that each one takes and the types that come back. Underneath there is a `fetch`, a URL, a JSON body and a status code, but a caller should not have to think about any of that to ask for user 1. You design the surface first, before any transport exists, because every later decision serves it.

There are two ways to build an SDK, and they split at the very first function. One takes the HTTP request as arguments and returns whatever arrives. The other names each operation and gives it a type. This module builds the second, and this lesson shows why the first is a trap.

## The loose client pushes every error to runtime

The tempting shortcut is one function that takes an HTTP method, a path and an optional body, and returns the parsed JSON. `loose.ts` has that function and a `main` that calls it.

```console runnable
$ mkdir -p ~/lab/a-typed-sdk-client/surface

$ cd ~/lab/a-typed-sdk-client/surface

$ cat > loose.ts <<'EOF'
// A loose surface, one call that takes strings and returns `any`.
async function api(method: string, path: string, body?: unknown): Promise<any> {
  // Pretend that this went over the network and parsed the JSON.
  return { id: "1", name: "Ada", email: "ada@example.com" }
}

async function main() {
  // A typo in the path, and nothing checks it.
  const user = await api("GET", "/uesrs/1")
  // A typo in the field, and `any` accepts it.
  console.log(user.nmae)
}
main()
EOF

$ tsc --noEmit loose.ts

$ tsx loose.ts
undefined
```

The return type is `Promise<any>`, and `any` is the whole problem. `main` holds two typos. The path says `/uesrs/1`, and the field read says `user.nmae`. Neither is caught, because a `string` path accepts any string and an `any` result has every property.

- `tsc --noEmit loose.ts` prints nothing, so the file type-checks with no errors.
- `tsx loose.ts` prints `undefined`. It does not crash, and it does not print the name Ada. The read of `nmae` returned `undefined`, because `any` let it through.

In a real program that `undefined` travels on, into a template, a database write or another request, until it fails somewhere far from the typo that caused it. The loose client did not remove the work of getting the call right. It moved that work from compile time to a bug report.

## The designed surface names operations

Now design the surface on purpose. The caller should not pass `"GET"` and a URL. They should ask for an operation by name, with exactly the arguments that it needs. That is an `interface` of methods.

```console runnable
$ cat > surface.ts <<'EOF'
export type User = { id: string; name: string; email: string }
export type NewUser = { name: string; email: string }

// The surface is what a caller sees. It has no URLs, no HTTP methods and
// no status codes.
export interface ApiClient {
  getUser(id: string): Promise<User>
  listUsers(): Promise<User[]>
  createUser(input: NewUser): Promise<User>
}

declare const client: ApiClient

async function main() {
  const user = await client.getUser("1")
  // The same typo, and now the compiler knows the type.
  console.log(user.nmae)
}
main()
EOF

$ tsc --noEmit surface.ts
surface.ts(17,20): error TS2339: Property 'nmae' does not exist on type 'User'.
```

`getUser` takes an `id` and returns a `Promise<User>`. `createUser` takes a `NewUser`, the fields that a caller supplies without the `id` that the server assigns, and returns the created `User`. `declare const client` is a stand-in that lets the file call the surface before anything implements it, and the next lessons supply the real implementation.

The same typo is now a read off a typed value, and `tsc` reports it. TS2339 points at line 17, column 20, which is the `nmae` in `user.nmae`, and says that `User` has no such property. The two files take the same effort to write. The difference is where the mistake shows up. The loose client finds it in production, and the designed surface finds it as you type.

## What the surface hides

Designing the surface is mostly deciding what not to expose. The caller of `getUser("1")` should never see these details.

- The URL. `/users/1` belongs to the SDK. If the service moves to `/v2/users/1`, the signature of the method does not change, so no caller breaks.
- The HTTP method. `GET` or `POST` is a detail of the transport. `getUser` and `createUser` name the intent, and the verb is a choice of implementation behind them.
- Status codes. A `404` becomes a typed error or an empty result, not a number that the caller switches on. The lesson on errors, auth and retries designs that error type.
- Headers and auth. The token goes in once, when the client is created, not on every call.

What the surface does expose is the vocabulary of the service, such as users, posts and the operations on them, in the caller's own language of typed functions. Everything in this module hangs off that one interface. The next lesson writes the `fetch` wrapper that the methods call. A later lesson derives signatures like these from a description of the API instead of writing each one by hand, and another makes sure that the data really matches the `Promise<User>` that the method promises.

```quiz
id: ds-why-any
question: "Why does a client method typed `Promise<any>` fail to catch a misspelled field like `user.nmae`?"
options:
  - text: "Every property access on an `any` value is allowed, because `any` opts out of checking, so the compiler never compares `nmae` against the real shape"
    correct: true
  - "`any` turns off checking only at runtime, because the compiler still checks every read"
  - "The field is checked only when `strict` is off, because strict mode skips `any`"
  - "`Promise` erases the type of its value, because a promise resolves later, so the result is never checked"
explain: "`any` is the escape hatch from the type system, and reading any property off it is allowed. The fix is to return a concrete type such as `User`, against which `nmae` is TS2339."
```

```quiz
id: ds-surface-hides
question: "In a well-designed SDK surface, where does the URL path of the API live?"
options:
  - text: "Inside the SDK, hidden from callers, because a method such as `getUser(id)` names the operation and builds the URL itself"
    correct: true
  - "At every call site, because each caller passes it as a string argument"
  - "In the return type of each method, because the type records where the data came from"
  - "In a global variable, because the caller sets it before each call"
explain: "The surface exposes operations, not transport. Hiding the URL makes a change of path a one-line edit in the SDK instead of a breaking change for every caller."
```

```mistakes
- **Returning `any` or `unknown` from the transport and stopping there.** `any` cancels checking, and `unknown` forces every call site to narrow or cast the result. The methods of the surface should return concrete types, with the narrowing done once inside the SDK.
- **Leaking HTTP into the signature of a method.** A method that takes `method: string` and `path: string` is the loose client wearing a type. Name the operation, and keep the verb and the URL inside.
- **Designing the surface around your endpoints instead of the tasks of the caller.** One REST endpoint is not always one good method. Group by what a caller wants to do, such as `getUser` and `listUsers`, even when that means that two methods hit one endpoint or one method hits two.
- **Putting auth on every call.** A token passed to `getUser`, `listUsers` and `createUser` alike is noise. It is a property of the client, set once when the client is created.
```

## Practice

```task
id: ds-design-surface
title: Design a typed surface
goal: |
  Work in `~/lab/a-typed-sdk-client/design`. Write `client.ts` with these
  exports.

  - A `Post` type with `id: string`, `title: string` and `views: number`.
  - A `NewPost` type with only `title: string`.
  - An interface `BlogClient` with three methods,
    `getPost(id: string): Promise<Post>`, `listPosts(): Promise<Post[]>`
    and `createPost(input: NewPost): Promise<Post>`.

  Each check writes a small probe that imports the type `BlogClient` from
  `./client.ts`, declares a client and calls `getPost("1")`. The first
  probe reads `.title` off the result and prints `compiles` when
  `tsc --noEmit` passes. The second reads `.ttle` and prints `rejected`
  when `tsc` reports that the property does not exist on the type.
setup: |
  mkdir -p /home/learner/lab/a-typed-sdk-client/design
hints:
  - "Write `export interface BlogClient { ... }` with the three method signatures."
  - "`NewPost` has only `title`, because the server sets the `id` and the `views`."
  - "A method that returns a list returns `Promise<Post[]>`."
checks:
  - name: the surface type-checks and a correct field read compiles
    run: 'cd /home/learner/lab/a-typed-sdk-client/design && printf ''import type { BlogClient } from "./client.ts"\ndeclare const c: BlogClient\nasync function main() { const p = await c.getPost("1"); console.log(p.title) }\nmain()\n'' > _ok.ts && tsc --noEmit _ok.ts && echo compiles'
    expect: compiles
  - name: a misspelled field is rejected
    run: 'cd /home/learner/lab/a-typed-sdk-client/design && printf ''import type { BlogClient } from "./client.ts"\ndeclare const c: BlogClient\nasync function main() { const p = await c.getPost("1"); console.log(p.ttle) }\nmain()\n'' > _bad.ts && (tsc --noEmit _bad.ts 2>&1 || true) | grep -q "does not exist on type" && echo rejected'
    expect: rejected
solution: |
  cd ~/lab/a-typed-sdk-client/design
  cat > client.ts <<'EOF'
  export type Post = { id: string; title: string; views: number }
  export type NewPost = { title: string }

  export interface BlogClient {
    getPost(id: string): Promise<Post>
    listPosts(): Promise<Post[]>
    createPost(input: NewPost): Promise<Post>
  }
  EOF
  printf 'import type { BlogClient } from "./client.ts"\ndeclare const c: BlogClient\nasync function main() { const p = await c.getPost("1"); console.log(p.title) }\nmain()\n' > _ok.ts
  tsc --noEmit _ok.ts && echo compiles
```
