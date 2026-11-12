---
id: designing-the-surface
title: "Designing the surface"
summary: "An SDK is the face a service turns to the programmers who call it, and the first decision — made before a single `fetch` is written — is what that face looks like: the methods, their arguments, and the types that come back. This lesson contrasts a loose client that takes a method and a URL string and hands back `any` with a designed surface of named, typed methods, shows a field typo sailing through the first and caught by the second, and sets the one rule the rest of the module serves: the caller names an operation, not an HTTP request."
minutes: 22
objectives:
  - "Separate the SDK surface — the methods a caller sees — from the transport underneath"
  - "See why a client that returns `any` pushes every error to runtime"
  - "Design named, typed methods whose arguments and results the compiler checks"
  - "Decide what the surface hides: URLs, HTTP methods, status codes, headers"
  - "State the module's throughline — operations as types, not strings"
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
    note: "The transport this module builds on. You design the surface first; this is the machinery it will sit on top of."
  - title: "TypeScript Handbook: Everyday Types"
    url: https://www.typescriptlang.org/docs/handbook/2/everyday-types.html
    kind: docs
    note: "The object and function types the surface is written in. Keep it open while you shape the methods."
---

## The surface is the product

An **SDK** — a software development kit — is a library that wraps a remote service so the people calling it write ordinary typed code instead of assembling HTTP requests by hand. Its value is almost entirely in its **surface**: the set of methods a caller sees, the arguments each one takes, and the types that come back. Underneath there is a `fetch`, a URL, a JSON body, a status code — but a caller should not have to think about any of that to ask "give me user 1". The surface is what you design first, before any transport exists, because every later decision serves it.

There are two ways to build the thing, and they diverge at the very first function. One takes the HTTP request as arguments and hands back whatever arrives. The other names each operation and types it. This module builds the second, and the whole point of this lesson is to feel why the first is a trap.

## The loose client pushes every error to runtime

Here is the tempting shortcut — one function that takes a method, a path, and an optional body, and returns the parsed JSON:

```console runnable
$ mkdir -p ~/lab/a-typed-sdk-client/surface

$ cd ~/lab/a-typed-sdk-client/surface

$ cat > loose.ts <<'EOF'
// A loose surface: one stringly-typed call that returns `any`.
async function api(method: string, path: string, body?: unknown): Promise<any> {
  // pretend this hit the network and parsed JSON
  return { id: "1", name: "Ada", email: "ada@example.com" }
}

async function main() {
  const user = await api("GET", "/uesrs/1") // typo in the path — nothing checks it
  console.log(user.nmae) // typo in the field — `any` accepts it
}
main()
EOF
```

The signature reads `Promise<any>`, and `any` is the problem in one word. Two typos live in `main`: the path says `/uesrs/1`, and the field read says `user.nmae`. Neither is caught, because a `string` path is any string and an `any` result has every property. The file type-checks:

```console
$ tsc --noEmit loose.ts
```

No output — a clean compile. Now run it:

```console
$ tsx loose.ts
undefined
```

`undefined`, not a crash and not Ada's name. The `nmae` read returned `undefined` because `any` let it through, and in a real program that `undefined` travels — into a template, a database write, another request — until it fails somewhere far from the typo that caused it. The loose client did not remove the work of getting the call right; it moved that work from compile time to a bug report.

## The designed surface names operations

Now design the surface on purpose. The caller should not pass `"GET"` and a URL; they should ask for an operation by name, with exactly the arguments it needs. That is an `interface` of methods:

```console runnable
$ cat > surface.ts <<'EOF'
export type User = { id: string; name: string; email: string }
export type NewUser = { name: string; email: string }

// The surface: what a caller sees. No URLs, no methods, no status codes.
export interface ApiClient {
  getUser(id: string): Promise<User>
  listUsers(): Promise<User[]>
  createUser(input: NewUser): Promise<User>
}

declare const client: ApiClient

async function main() {
  const user = await client.getUser("1")
  console.log(user.nmae) // typo — now the compiler sees the type
}
main()
EOF
```

`getUser` takes an `id` and returns a `Promise<User>`. `createUser` takes a `NewUser` — the fields a caller supplies, without the server-assigned `id` — and returns the created `User`. The `declare const client` is a stand-in so we can call the surface before building it; the next lessons supply the real implementation. The same field typo as before is now a read off a typed value:

```console
$ tsc --noEmit surface.ts
surface.ts(15,20): error TS2339: Property 'nmae' does not exist on type 'User'.
```

`TS2339` — caught at compile time, pointing at the exact character. The difference between the two files is not effort; both are a few lines. It is where the mistake surfaces. The loose client finds it in production; the designed surface finds it as you type.

## What the surface hides

Designing the surface is mostly deciding what *not* to expose. The caller of `getUser("1")` should never see:

- **The URL.** `/users/1` is the SDK's business. If the service moves to `/v2/users/1`, the method signature does not change, so no caller breaks.
- **The HTTP method.** `GET` versus `POST` is a transport detail. `getUser` and `createUser` encode the intent; the verb is an implementation choice behind them.
- **Status codes.** A `404` becomes a typed error or an empty result, not a number the caller switches on. (The errors-auth-and-retries lesson designs that error type.)
- **Headers and auth.** The token goes in when the client is created, not on every call.

What the surface *does* expose is the vocabulary of the service — users, posts, the operations on them — in the caller's own language of typed functions. Everything in this module hangs off that one interface: the next lesson writes the `fetch` wrapper the methods call, a later lesson derives signatures like these from a description of the API instead of writing each by hand, and another makes the `Promise<User>` a promise the data actually kept.

```quiz
id: ds-why-any
question: "Why does a client method typed `Promise<any>` fail to catch a misspelled field like `user.nmae`?"
options:
  - text: "`any` opts out of checking — every property access on an `any` value is allowed, so the compiler never compares `nmae` against the real shape"
    correct: true
  - "`any` only disables checking at runtime, not at compile time"
  - "The field is checked, but only when `strict` is off"
  - "`Promise` erases the element type, so the result is always unchecked"
explain: "`any` is the escape hatch from the type system: reading any property off it is permitted. The fix is to return a concrete type like `User`, against which `nmae` is an error."
```

```quiz
id: ds-surface-hides
question: "In a well-designed SDK surface, where does the API's URL path live?"
options:
  - text: "Inside the SDK, hidden from callers — a method like `getUser(id)` names the operation and builds the URL internally"
    correct: true
  - "In every call site, passed as a string argument"
  - "In the return type of each method"
  - "In a global variable the caller sets before each call"
explain: "The surface exposes operations, not transport. Hiding the URL means a path change is a one-line edit in the SDK, not a breaking change for every caller."
```

```mistakes
- **Returning `any` or `unknown` from the transport and stopping there.** `any` cancels checking; `unknown` forces a cast at every call site. The surface's methods should return concrete types, with the narrowing done once inside the SDK.
- **Leaking HTTP into the method signature.** A method that takes a `method: string` and a `path: string` is the loose client wearing a type. Name the operation; keep the verb and URL inside.
- **Designing the surface around your endpoints instead of the caller's tasks.** One REST endpoint is not always one good method. Group by what a caller wants to do — `getUser`, `listUsers` — even when that means two methods hit one endpoint or one method hits two.
- **Putting auth on every call.** A token passed to `getUser`, `listUsers`, and `createUser` alike is noise. It is a property of the client, set once when the client is created.
```

```task
id: ds-design-surface
title: Design a typed surface
goal: |
  Work in `~/lab/a-typed-sdk-client/design`. Create `client.ts` that exports a `Post` type (`id: string`, `title: string`, `views: number`), a `NewPost` type (`title: string` only), and an interface `BlogClient` with three methods: `getPost(id: string): Promise<Post>`, `listPosts(): Promise<Post[]>`, and `createPost(input: NewPost): Promise<Post>`.

  A probe `declare`s a `BlogClient`, calls `getPost("1")`, and reads `.title` off the result — it must type-check. A second probe reads `.ttle` and must fail to compile.
setup: |
  mkdir -p /home/learner/lab/a-typed-sdk-client/design
hints:
  - "`export interface BlogClient { ... }` with the three method signatures."
  - "`NewPost` has only `title` — the `id` and `views` are the server's to set."
  - "A method returning a list is `Promise<Post[]>`."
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
