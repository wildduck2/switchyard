---
id: endpoints-as-types
title: "Endpoints as types"
summary: "Writing one method signature for each endpoint works until the API has forty endpoints. Then the surface is forty nearly identical lines that drift away from the real routes. This lesson replaces them with a single type that names each endpoint with the shapes of its request and its response. A mapped type and indexed access derive the whole client type from it. Adding an endpoint is then one entry in a map, and its method signature follows, checked exactly as if you had written it by hand."
minutes: 28
objectives:
  - "Describe a set of endpoints as one `type`, each with its params and its response"
  - "Derive the method signatures of the client with a mapped type over that description"
  - "Read the shapes of each endpoint with indexed access, as in `E[K][\"response\"]`"
  - "See why the description must be a `type` and not an `interface` to satisfy the constraint"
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
    note: "Why a `type` alias satisfies `Record<string, Endpoint>` and an `interface` does not. An interface has no implicit index signature."
---

## One description, every signature

The surface in the first lesson had three methods, written by hand. A real SDK has dozens, and every one has the same shape, a name, the arguments that it takes and the type that it returns. Writing each signature out is repetitive, and repeated code drifts. A method whose return type no longer matches its endpoint is a lie that the compiler cannot catch, because the signature is the only source of truth.

The fix is to make the endpoints data, one type that lists them, and to derive the methods of the client from it. You add an endpoint by adding an entry, and its method signature appears, typed, with no second edit. This lesson puts two tools from earlier modules to work on a real surface, a mapped type that turns the list into methods and indexed access that reads the pieces of each entry. [[mapped-types]] and [[keyof-and-indexed-access]] introduced them.

## The endpoint map

Start by describing what an endpoint is, and then list the endpoints.

```console runnable
$ mkdir -p ~/lab/a-typed-sdk-client/endpoints

$ cd ~/lab/a-typed-sdk-client/endpoints

$ cat > api.ts <<'EOF'
export type User = { id: string; name: string; email: string }
export type NewUser = { name: string; email: string }

// Every endpoint has the params that a call takes and the type that it returns.
export type Endpoint = { params: unknown; response: unknown }

// The API as data, with one entry for each operation.
export type Api = {
  getUser: { params: { id: string }; response: User }
  listUsers: { params: {}; response: User[] }
  createUser: { params: NewUser; response: User }
}

// The derived client, with one method for each entry, typed from that entry.
export type Client<E extends Record<string, Endpoint>> = {
  [K in keyof E]: (params: E[K]["params"]) => Promise<E[K]["response"]>
}
EOF

$ tsc --noEmit api.ts
```

These commands print nothing, so the types check on their own. Three types do the work.

- `Endpoint` is the shape of one entry, a `params` and a `response`, both `unknown` for now.
- `Api` is the list. Each key is an operation, and each value holds its two shapes.
- `Client<E>` is the derived type. Read it as "for each key `K` in `E`, a method that takes the `params` of that entry and returns a `Promise` of its `response`".

The two type-level operators are in that last type. `[K in keyof E]` is a mapped type. It walks every key of `E` and produces a property for each one, like a `for` loop over the keys, but at the type level. `E[K]["params"]` is indexed access. `E[K]` is one endpoint, and `["params"]` reads its `params` field, the same bracket syntax as reading a property of a value, applied to a type. Together they build an object type whose keys are the names of the endpoints and whose values are methods shaped by each endpoint.

## The derived type is a real signature

`Client<Api>` is not a vague object. It is exactly the three methods that you would have written by hand, and it checks calls the same way. A correct call compiles.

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

This prints nothing, so the calls are clean. `getUser` took `{ id: string }` and returned a `Promise<User>`, and `createUser` took a `NewUser`. Both signatures came from the map, and neither was written out. `good.ts` imports only types, with `import type`, so `tsc` needs no extra flag for the `.ts` extension. Now pass a param of the wrong type.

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

$ tsc --noEmit bad.ts
bad.ts(4,39): error TS2322: Type 'number' is not assignable to type 'string'.
```

Line 4, column 39 is the `id` in `{ id: 1 }`. `1` is a `number`, but the derived signature wants `{ id: string }`, so TS2322 reports that the value cannot be assigned. The derivation did not weaken the types. It produced the same checks from less code.

## Why `type` and not `interface`

There is one trap worth meeting on purpose. `Client<E>` constrains its parameter with `E extends Record<string, Endpoint>`, which means any object whose values are endpoints. Write the same map as an `interface` instead of a `type`, and the constraint fails.

```console runnable
$ cat > iface.ts <<'EOF'
import type { Client, User, NewUser } from "./api.ts"

// The same map, written as an interface instead of a type.
interface ApiShape {
  getUser: { params: { id: string }; response: User }
  listUsers: { params: {}; response: User[] }
  createUser: { params: NewUser; response: User }
}

type Broken = Client<ApiShape>
EOF

$ tsc --noEmit iface.ts
iface.ts(10,22): error TS2344: Type 'ApiShape' does not satisfy the constraint 'Record<string, Endpoint>'.
  Index signature for type 'string' is missing in type 'ApiShape'.
```

TS2344 points at line 10, column 22, the `ApiShape` passed to `Client`. The second line gives the reason. An `interface` has no implicit index signature, so TypeScript does not assume that it can be indexed by any `string`. An interface can be merged with later declarations of the same name, and a member added that way might not be an `Endpoint`. An object type written with `type` is closed, so TypeScript treats it as indexable and checks every member against `Endpoint`. For a description that you map over, use `type`. This is one of the few places where the choice between `type` and `interface` is forced and not a matter of style.

## An implementation must match the derived type

The payoff is that a real client object is checked against `Client<Api>`. A method that returns the wrong shape fails to compile, and there is no separate interface to keep in sync.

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

The parameter `p` of each method is typed from the map. For `getUser`, `p` is `{ id: string }`, so `p.id` is a `string` with no annotation. `user: Ada` comes from `getUser`. `created: 99 Grace` comes from `createUser`, which returned the `id` `"99"` with the name that was passed in. Now drop a required field from a return value.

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

$ tsc --noEmit wrongimpl.ts
wrongimpl.ts(3,25): error TS2322: Type 'Promise<{ id: string; name: string; }>' is not assignable to type 'Promise<User>'.
  Property 'email' is missing in type '{ id: string; name: string; }' but required in type 'User'.
```

`getUser` forgot `email`. TS2322 points at line 3, column 25, the object that `getUser` returns, and the second line names the missing field. The map is now the single place where the API is described. A later lesson adds the runtime half, so that the `response` type that each method promises is checked against the data instead of only asserted.

```quiz
id: eat-mapped-type
question: "What does `[K in keyof E]` do in `type Client<E> = { [K in keyof E]: ... }`?"
options:
  - text: "It walks every key of `E` and produces one property for each key, because it is a mapped type, like a loop over the keys at the type level"
    correct: true
  - "It declares a single property named `K`, because `K` is written inside the brackets"
  - "It restricts `E` to exactly one key, because `K` stands for a single key"
  - "It is code that iterates the object at startup, because `in` is the JavaScript loop keyword"
explain: "A mapped type `[K in keyof E]` iterates the keys of `E` and builds a property for each. It exists only in the types, and no code runs. Here it turns each entry of the endpoint map into a method."
```

```quiz
id: eat-indexed-access
question: "In the derived method type `(params: E[K][\"params\"]) => Promise<E[K][\"response\"]>`, what is `E[K][\"response\"]`?"
options:
  - text: "The `response` type read out of the endpoint entry `E[K]`, because indexed access works on types like a property read, so each method returns exactly the response type of its endpoint"
    correct: true
  - "A property lookup on each call, because the brackets run when the method is called"
  - "A default value for a missing response, because the brackets supply a fallback"
  - "The string literal `\"response\"`, because the key is written in quotes"
explain: "`E[K]` is the type of one endpoint, and `[\"response\"]` indexes into it to get the type of its `response` member. It is the type-level version of reading a property, and it keeps the return type of each method tied to its endpoint."
```

```mistakes
- **Writing the endpoint map as an `interface`.** An `interface` has no implicit index signature, so it fails the `extends Record<string, Endpoint>` constraint with TS2344. Use a `type` alias for anything that you map over or index with an arbitrary string.
- **Writing `params: {}` for an endpoint that takes nothing.** `{}` is the type of every value except `null` and `undefined`. The `listUsers` entry in this lesson uses it, so `client.listUsers(5)` and `client.listUsers({ page: 2 })` both compile. Write `params: Record<string, never>` instead. Then `listUsers({})` still compiles, `listUsers(5)` is TS2345, and `listUsers({ page: 2 })` is TS2322.
- **Expecting the mapped type to run.** `[K in keyof E]` produces no code. It shapes the type that a value must have. The value, the real client, is still something that you build, and the compiler checks it against the derived type.
- **Annotating the params of each method in the implementation.** `async (p: { id: string }) => ...` repeats the type that `Client<Api>` already gives `p`, so a change to the map now means two edits. A wrong annotation is still caught, as a TS2322 whose message runs to five lines about incompatible parameters. Leave the parameters unannotated, and let the annotation on the object type them.
```

## Practice

```task
id: eat-derive-client
title: Derive a client type from an endpoint map
goal: |
  Work in `~/lab/a-typed-sdk-client/derive`. Write `api.ts` with these
  exports.

  - A `Post` type with `id: string` and `title: string`.
  - An `Endpoint` type, `{ params: unknown; response: unknown }`.
  - A `type Blog` with two entries,
    `getPost: { params: { id: string }; response: Post }` and
    `listPosts: { params: {}; response: Post[] }`.
  - A `type Client<E extends Record<string, Endpoint>>` that maps each key
    `K` to `(params: E[K]["params"]) => Promise<E[K]["response"]>`.

  The first check writes a probe that implements `Client<Blog>` with a
  `getPost` that returns the title `Hello`, calls it and runs the probe
  with `tsx`, expecting `Hello`. The second writes a probe that calls
  `getPost({ id: 1 })` and prints `rejected` when `tsc` reports that the
  type is not assignable.
setup: |
  mkdir -p /home/learner/lab/a-typed-sdk-client/derive
hints:
  - "`type Client<E extends Record<string, Endpoint>> = { [K in keyof E]: (params: E[K][\"params\"]) => Promise<E[K][\"response\"]> }`."
  - "`Blog` must be a `type`, not an `interface`, or it will not satisfy `Record<string, Endpoint>`."
  - "In the implementation, leave the method parameter unannotated, because the `Client<Blog>` annotation types it."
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
