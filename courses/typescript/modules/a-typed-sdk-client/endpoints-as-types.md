---
id: endpoints-as-types
title: "Endpoints as types"
summary: "Writing one method signature per endpoint works until the API has forty of them, and then the surface is forty near-identical lines that drift from the real routes; this lesson replaces them with a single type that names each endpoint and its request and response shapes, and derives the whole client type from it with a mapped type and indexed access, so adding an endpoint is one entry in a map and every method signature follows from it, checked the same as if you had written it by hand."
minutes: 28
objectives:
  - "Describe a set of endpoints as one `type` — each with its params and response"
  - "Derive the client's method signatures with a mapped type over that description"
  - "Pull each endpoint's shapes out with indexed access (`E[K][\"response\"]`)"
  - "See why the description must be a `type`, not an `interface`, to satisfy the constraint"
  - "Check an implementation against the derived type instead of a hand-written one"
sources:
  - title: "TypeScript Handbook: Mapped Types"
    url: https://www.typescriptlang.org/docs/handbook/2/mapped-types.html
  - title: "TypeScript Handbook: Indexed Access Types"
    url: https://www.typescriptlang.org/docs/handbook/2/indexed-access-types.html
  - title: "TypeScript Handbook: Keyof Type Operator"
    url: https://www.typescriptlang.org/docs/handbook/2/keyof-types.html
resources:
  - title: "TypeScript Handbook: Generic Constraints"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html#generic-constraints
    kind: docs
    note: "`E extends Record<string, Endpoint>` is a generic constraint. This is the section that explains the `extends` in a type parameter."
  - title: "TypeScript Handbook: Index Signatures"
    url: https://www.typescriptlang.org/docs/handbook/2/objects.html#index-signatures
    kind: reference
    note: "Why a `type` alias satisfies `Record<string, Endpoint>` and an `interface` does not — an interface has no implicit index signature."
---

## One description, every signature

The surface in the first lesson had three methods, hand-written. A real SDK has dozens, and every one of them is the same shape: a name, the arguments it takes, the type it returns. Writing each signature out is repetitive, and repetition drifts — a method whose return type no longer matches the endpoint is a lie the compiler cannot catch, because the signature *is* the source of truth.

The fix is to make the endpoints **data** — one type that lists them — and derive the client's methods from it. Add an endpoint by adding an entry; its method signature appears, typed, with no second edit. This is the lesson where TypeScript's type-level tools earn the module: a **mapped type** to turn the list into methods, and **indexed access** to read each entry's pieces — the tools [[mapped-types]] and [[keyof-and-indexed-access]] introduced, put to work on a real surface.

## The endpoint map

Start by describing what an endpoint *is*, then list the endpoints:

```console runnable
$ mkdir -p ~/lab/a-typed-sdk-client/endpoints

$ cd ~/lab/a-typed-sdk-client/endpoints

$ cat > api.ts <<'EOF'
export type User = { id: string; name: string; email: string }
export type NewUser = { name: string; email: string }

// What every endpoint has: the params a call takes, the type it returns.
export type Endpoint = { params: unknown; response: unknown }

// The API as data: one entry per operation.
export type Api = {
  getUser: { params: { id: string }; response: User }
  listUsers: { params: {}; response: User[] }
  createUser: { params: NewUser; response: User }
}

// Derive the client: one method per entry, typed from that entry.
export type Client<E extends Record<string, Endpoint>> = {
  [K in keyof E]: (params: E[K]["params"]) => Promise<E[K]["response"]>
}
EOF
```

Three types do the work. `Endpoint` is the shape of one entry — `params` and `response`, both `unknown` for now. `Api` is the list: each key is an operation, each value its two shapes. And `Client<E>` is the derived type — read it as "for each key `K` in `E`, a method that takes that entry's `params` and returns a `Promise` of that entry's `response`".

The two type-level operators are in that last block. `[K in keyof E]` is a **mapped type**: it walks every key of `E` and produces a property for it, exactly like a `for` loop over the keys but at the type level. And `E[K]["params"]` is **indexed access**: `E[K]` is one endpoint, and `["params"]` reads its `params` field — the same bracket syntax as reading a value's property, applied to a type. Together they say: build an object type whose keys are the endpoint names and whose values are methods shaped by each endpoint.

It type-checks on its own:

```console
$ tsc --noEmit api.ts
```

## The derived type is a real signature

`Client<Api>` is not a vague object — it is exactly the three methods you would have written by hand, and it checks calls the same way. A correct call compiles:

```console runnable
$ cat > good.ts <<'EOF'
import type { Api, Client } from "./api.ts"
declare const client: Client<Api>
async function main() {
  const user = await client.getUser({ id: "1" })
  console.log(user.name)
  const created = await client.createUser({ name: "Ada", email: "ada@x.com" })
  console.log(created.id)
}
main()
EOF

$ tsc --noEmit good.ts
```

No output — clean. `getUser` took `{ id: string }` and returned a `Promise<User>`, `createUser` took a `NewUser`; both derived from the map, neither written out. Now pass the wrong type for a param:

```console runnable
$ cat > bad.ts <<'EOF'
import type { Api, Client } from "./api.ts"
declare const client: Client<Api>
async function main() {
  const user = await client.getUser({ id: 1 })
  console.log(user.name)
}
main()
EOF
```

```console
$ tsc --noEmit bad.ts
bad.ts(6,39): error TS2322: Type 'number' is not assignable to type 'string'.
```

`id: 1` is a `number`, but the derived signature wants `{ id: string }`, so `TS2339`'s cousin `TS2322` — an assignability error — lands on the argument. The derivation did not weaken the types; it produced the same checks from less code.

## Why `type` and not `interface`

There is one trap worth meeting on purpose. `Client<E>` constrains its parameter with `E extends Record<string, Endpoint>` — "any object whose values are endpoints". Write `Api` as an `interface` instead of a `type`, and that constraint fails:

```text
error TS2344: Type 'Api' does not satisfy the constraint 'Record<string, Endpoint>'.
  Index signature for type 'string' is missing in type 'Api'.
```

An `interface` has no implicit **index signature** — TypeScript will not assume an interface can be indexed by an arbitrary `string`, because an interface is open to later extension and a new, non-`Endpoint` member could be declared. A `type` alias is closed, so it structurally satisfies `Record<string, Endpoint>`. For a description you map over, reach for `type`. (This is one of the few places the `type` / `interface` choice is forced rather than style.)

## An implementation must match the derived type

The payoff: an actual client object is checked against `Client<Api>`, so a method that returns the wrong shape fails to compile — no separate interface to keep in sync.

```console runnable
$ cat > impl.ts <<'EOF'
import type { Api, Client } from "./api.ts"

const client: Client<Api> = {
  getUser: async (p) => ({ id: p.id, name: "Ada", email: "ada@x.com" }),
  listUsers: async () => [],
  createUser: async (p) => ({ id: "99", name: p.name, email: p.email }),
}

async function main() {
  const user = await client.getUser({ id: "1" })
  console.log("user:", user.name)
  const created = await client.createUser({ name: "Grace", email: "grace@x.com" })
  console.log("created:", created.id, created.name)
}
main()
EOF

$ tsx impl.ts
user: Ada
created: 99 Grace
```

Each method's parameter `p` is typed from the map — `getUser`'s `p` is `{ id: string }`, so `p.id` is a `string` with no annotation. Drop a required field from a return value and the whole object fails:

```console runnable
$ cat > wrongimpl.ts <<'EOF'
import type { Api, Client } from "./api.ts"
const client: Client<Api> = {
  getUser: async (p) => ({ id: p.id, name: "Ada" }),
  listUsers: async () => [],
  createUser: async (p) => ({ id: "99", name: p.name, email: p.email }),
}
console.log(client)
EOF
```

```console
$ tsc --noEmit --allowImportingTsExtensions wrongimpl.ts
wrongimpl.ts(4,25): error TS2322: Type 'Promise<{ id: string; name: string; }>' is not assignable to type 'Promise<User>'.
  Property 'email' is missing in type '{ id: string; name: string; }' but required in type 'User'.
```

`getUser` forgot `email`, and the error points at the exact method with the missing field named. The map is now the single place the API is described; a later lesson adds the runtime half, so the `response` type each method promises is one the data is checked against, not just asserted.

```quiz
id: eat-mapped-type
question: "What does `[K in keyof E]` do in `type Client<E> = { [K in keyof E]: ... }`?"
options:
  - text: "It is a mapped type — it walks every key of `E` and produces one property per key, like a loop over the keys at the type level"
    correct: true
  - "It declares a single property literally named `K`"
  - "It restricts `E` to have exactly one key"
  - "It is runtime code that iterates the object at startup"
explain: "A mapped type `[K in keyof E]` iterates the keys of `E` and builds a property for each. It is purely type-level — no code runs. Here it turns each endpoint entry into a method."
```

```quiz
id: eat-indexed-access
question: "In the derived method type `(params: E[K][\"params\"]) => Promise<E[K][\"response\"]>`, what is `E[K][\"response\"]`?"
options:
  - text: "Indexed access — it reads the `response` type out of the endpoint entry `E[K]`, so each method returns exactly that endpoint's response type"
    correct: true
  - "A runtime property lookup that happens on each call"
  - "A default value used when the response is missing"
  - "The string literal `\"response\"`"
explain: "`E[K]` is one endpoint's type; `[\"response\"]` indexes into it to get the `response` member's type. It is the type-level equivalent of reading a property, and it keeps each method's return tied to its endpoint."
```

```mistakes
- **Writing the endpoint map as an `interface`.** An `interface` has no implicit index signature, so it fails the `extends Record<string, Endpoint>` constraint with `TS2344`. Use a `type` alias for anything you map over or index by arbitrary string.
- **Typing `params` or `response` as `any` in `Endpoint`.** `any` makes every derived method accept and return anything — the derivation still runs, but it derives nothing useful. Use `unknown` as the base; each entry narrows it.
- **Expecting the mapped type to run.** `[K in keyof E]` produces no code. It shapes the type a value must have; the value — the real client — is still something you build and the compiler checks against the derived type.
- **Deriving signatures but hand-writing the implementation's types anyway.** If you annotate each method's params inside the implementation, you have reintroduced the drift. Let the `Client<Api>` annotation on the object flow the types inward; leave the method params unannotated.
```

```task
id: eat-derive-client
title: Derive a client type from an endpoint map
goal: |
  Work in `~/lab/a-typed-sdk-client/derive`. Create `api.ts` exporting: a `Post` type (`id: string`, `title: string`), an `Endpoint` type (`{ params: unknown; response: unknown }`), a `type Blog` with two entries — `getPost: { params: { id: string }; response: Post }` and `listPosts: { params: {}; response: Post[] }` — and a `type Client<E extends Record<string, Endpoint>>` that maps each key to `(params: E[K]["params"]) => Promise<E[K]["response"]>`.

  One probe implements `Client<Blog>` and prints a post title (must run). One probe calls `getPost({ id: 1 })` and must fail to compile.
setup: |
  mkdir -p /home/learner/lab/a-typed-sdk-client/derive
hints:
  - "`type Client<E extends Record<string, Endpoint>> = { [K in keyof E]: (params: E[K][\"params\"]) => Promise<E[K][\"response\"]> }`."
  - "`Blog` must be a `type`, not an `interface`, or it will not satisfy `Record<string, Endpoint>`."
  - "In the implementation, leave the method parameter unannotated — the `Client<Blog>` annotation types it."
checks:
  - name: an implementation of the derived type runs
    run: 'cd /home/learner/lab/a-typed-sdk-client/derive && printf ''import type { Blog, Client } from "./api.ts"\nconst c: Client<Blog> = { getPost: async (p) => ({ id: p.id, title: "Hello" }), listPosts: async () => [] }\nasync function main() { console.log((await c.getPost({ id: "1" })).title) }\nmain()\n'' > _ok.ts && tsx _ok.ts'
    expect: Hello
  - name: a wrong param type is rejected
    run: 'cd /home/learner/lab/a-typed-sdk-client/derive && printf ''import type { Blog, Client } from "./api.ts"\ndeclare const c: Client<Blog>\nasync function main() { await c.getPost({ id: 1 }) }\nmain()\n'' > _bad.ts && (tsc --noEmit _bad.ts 2>&1 || true) | grep -q "not assignable to type" && echo rejected'
    expect: rejected
solution: |
  cd ~/lab/a-typed-sdk-client/derive
  cat > api.ts <<'EOF'
  export type Post = { id: string; title: string }
  export type Endpoint = { params: unknown; response: unknown }
  export type Blog = {
    getPost: { params: { id: string }; response: Post }
    listPosts: { params: {}; response: Post[] }
  }
  export type Client<E extends Record<string, Endpoint>> = {
    [K in keyof E]: (params: E[K]["params"]) => Promise<E[K]["response"]>
  }
  EOF
  printf 'import type { Blog, Client } from "./api.ts"\nconst c: Client<Blog> = { getPost: async (p) => ({ id: p.id, title: "Hello" }), listPosts: async () => [] }\nasync function main() { console.log((await c.getPost({ id: "1" })).title) }\nmain()\n' > _ok.ts
  tsx _ok.ts
```
