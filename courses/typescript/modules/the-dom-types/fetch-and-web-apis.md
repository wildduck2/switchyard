---
id: fetch-and-web-apis
title: fetch and the web APIs
summary: "`fetch` is typed `(input) => Promise<Response>`, and the `Response` carries the request's outcome: `ok` is a `boolean`, `status` a `number`, `headers.get(name)` a `string | null`. The one place the types stop helping is the body — `response.json()` returns `Promise<any>`, because no one can know the shape of bytes off the network. That `any` is the seam where type safety ends and validation must begin. This lesson reads the `Response` types, writes a typed `fetch` wrapper that narrows the `any` into a known shape, and places `fetch` among the other Web APIs the `dom` lib describes."
minutes: 26
objectives:
  - "Read the types of `fetch`, `Response.ok`, `Response.status` and `Response.headers.get`"
  - "Explain why `response.json()` returns `Promise<any>`"
  - "Narrow the `any` from a response body into a known type before using it"
  - "Check `response.ok` before reading a body"
  - "Recognize other Web APIs the `dom` lib provides, like `URL` and `localStorage`"
sources:
  - title: "MDN: fetch"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/fetch
  - title: "MDN: Response"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Response
  - title: "TypeScript Handbook: unknown and narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
resources:
  - title: "MDN: Response.json"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Response/json
    kind: docs
    note: "Parses the body as JSON and resolves to its value. The result is untyped on purpose; this lesson narrows it with a guard before use."
  - title: "MDN: URL"
    url: https://developer.mozilla.org/en-US/docs/Web/API/URL
    kind: reference
    note: "One of the other Web APIs the dom lib types — a parsed URL with typed parts. Mentioned here as part of the wider Web API surface fetch belongs to."
---

## fetch returns a Promise of a Response

`fetch` is a global the `dom` lib declares (and modern Node provides it too). Its type is `(input, init?) => Promise<Response>`. Probe the call and the `Response`'s own fields at once:

```console runnable
$ mkdir -p ~/lab/the-dom-types/fetch

$ cd ~/lab/the-dom-types/fetch

$ cat > reveal.ts <<'EOF'
const call: number = fetch("https://example.com/api")

async function load() {
  const res = await fetch("https://example.com/api")
  const okProbe: number = res.ok
  const statusProbe: string = res.status
  const body: number = res.json()
  const headerProbe: number = res.headers.get("content-type")
}
EOF

$ tsc --noEmit reveal.ts
reveal.ts(1,7): error TS2322: Type 'Promise<Response>' is not assignable to type 'number'.
reveal.ts(5,9): error TS2322: Type 'boolean' is not assignable to type 'number'.
reveal.ts(6,9): error TS2322: Type 'number' is not assignable to type 'string'.
reveal.ts(7,9): error TS2322: Type 'Promise<any>' is not assignable to type 'number'.
reveal.ts(8,9): error TS2322: Type 'string | null' is not assignable to type 'number'.
  Type 'null' is not assignable to type 'number'.
```

Read the errors as a table of types:

- `fetch(...)` → `Promise<Response>`. You `await` it (or `.then` it) to get the `Response`.
- `res.ok` → `boolean`. True for a `2xx` status.
- `res.status` → `number`. The HTTP code, like `200` or `404`.
- `res.json()` → `Promise<any>`. The body, and the one weak spot — see below.
- `res.headers.get("content-type")` → `string | null`. A header that may not be present.

```quiz
id: fetch-promise-response
question: "What does `fetch(\"/data\")` return, before any `await`?"
options:
  - text: "`Promise<Response>` — you await it to get the `Response`, then read the body from that"
    correct: true
  - "`Response` directly"
  - "`Promise<any>` — the parsed body"
  - "`string` — the response text"
explain: "`fetch` resolves to a `Response` object, so its type is `Promise<Response>`. The `Response` exposes `ok`, `status` and `headers`; reading the body is a second async step (`res.json()` or `res.text()`)."
```

## response.json() is where types end

Every field above is precisely typed except one: `res.json()` resolves to `any`. That is not an oversight — it is the truth. The bytes coming back from a server are unknown until they arrive; TypeScript has no way to know their shape, so it hands you `any`, the type that disables checking. If you write `const user = await res.json()` and then `user.naem` (misspelled), the compiler says nothing, and you get `undefined` at runtime. The network is the boundary where compile-time knowledge stops.

The fix is to treat the body as `unknown` and *validate* it before use. Here is a typed wrapper that checks the status, takes the body as `unknown`, proves its shape with a type guard (from [[type-guards-and-assertions]]), and only then returns a typed value:

```console runnable
$ cat > getuser.ts <<'EOF'
interface User {
  id: number
  name: string
}

function isUser(value: unknown): value is User {
  return (
    typeof value === "object" &&
    value !== null &&
    typeof (value as Record<string, unknown>).id === "number" &&
    typeof (value as Record<string, unknown>).name === "string"
  )
}

async function getUser(url: string): Promise<User> {
  const res = await fetch(url)
  if (!res.ok) {
    throw new Error("HTTP " + res.status)
  }
  const data: unknown = await res.json()
  if (!isUser(data)) {
    throw new Error("unexpected shape")
  }
  return data
}
EOF

$ tsc --noEmit getuser.ts

$ echo "exit $?"
exit 0
```

The shape of this wrapper is the pattern to copy:

- **Check `res.ok` first.** A `404` still resolves the `fetch` promise successfully — `fetch` only rejects on a network failure, not an HTTP error. So you must test `res.ok` (or `res.status`) yourself, or you will parse an error page as data.
- **Type the body as `unknown`, not `any`.** Assigning `await res.json()` to `const data: unknown` forces a check before any use — the opposite of the silent `any`.
- **Validate, then return.** The `isUser` guard narrows `unknown` to `User`, so the returned value is typed and real. A full project reaches for a schema library instead of a hand-written guard; that is [[runtime-validation]].

```quiz
id: fetch-json-any
question: "`const user = await res.json()`. Why is `user.naem` (a typo) not caught by the compiler?"
options:
  - text: "`res.json()` returns `Promise<any>`, and `any` disables checking — the typo surfaces only at runtime as `undefined`"
    correct: true
  - "The compiler does catch it; the example is wrong"
  - "`res.json()` returns `Promise<unknown>`, which allows any property"
  - "JSON keys are never checked in any language"
explain: "The body's shape is unknown at compile time, so `res.json()` is typed `any`. Assigning it to `unknown` instead, then validating with a guard, restores safety. `any` says 'trust me'; `unknown` says 'prove it'."
```

## fetch is one of many Web APIs

`fetch` and `Response` are part of the larger Web API surface the `dom` lib types — the same library this module opened with. A few you will meet often, all typed out of the box:

- `URL` and `URLSearchParams` — parse and build URLs with typed parts: `new URL(href).hostname`, `params.get("q")`.
- `localStorage` and `sessionStorage` — key/value stores whose `getItem` returns `string | null`.
- `FormData` — the form-field collection, central to [[typed-forms-and-events]].
- `AbortController` — cancel a `fetch` with a typed `signal`.

They share the DOM lib's character: real, typed, and browser-only. In Node, `fetch`, `URL` and `URLSearchParams` exist, but `localStorage` and `document` do not — another reminder to match `lib` to the runtime, which [[typing-node]] takes up.

```mistakes
- **Assuming `fetch` rejects on a `404`.** It resolves successfully for any HTTP response; only a network failure rejects. Check `res.ok` before reading the body.
- **Using `await res.json()` as `any`.** The result is unchecked. Assign it to `unknown` and validate the shape before you touch it.
- **Reading the body twice.** A `Response` body is a one-shot stream; calling `res.json()` after `res.text()` throws. Read it once.
- **Forgetting `headers.get` can be `null`.** A missing header returns `null`, not `\"\"`. Guard it before using the string.
```

## Practice

```task
id: fetch-wrapper
title: Type a fetch wrapper
goal: |
  Work in `~/lab/the-dom-types/fetch`. Write `post.ts` with an `interface Post { id: number; title: string }`, a type guard `isPost(value: unknown): value is Post`, and an `async function getPost(url: string): Promise<Post>` that calls `fetch`, throws if `!res.ok`, reads the body into a `const data: unknown`, validates it with `isPost`, and returns it. Confirm it type-checks under `tsc --noEmit`.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/fetch
hints:
  - 'The guard checks `typeof value === "object" && value !== null` then the `id` and `title` fields.'
  - 'Assign `await res.json()` to `const data: unknown`, not `any`.'
  - 'Throw on `!res.ok` before reading the body, and on a failed `isPost`.'
checks:
  - name: The typed wrapper type-checks
    run: cd /home/learner/lab/the-dom-types/fetch && tsc --noEmit post.ts && echo clean
    expect: clean
  - name: The body is taken as unknown, then validated
    run: cd /home/learner/lab/the-dom-types/fetch && grep -Eq 'data:[[:space:]]unknown' post.ts && grep -q 'isPost' post.ts && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/fetch
  cat > post.ts <<'EOF'
  interface Post {
    id: number
    title: string
  }

  function isPost(value: unknown): value is Post {
    return (
      typeof value === "object" &&
      value !== null &&
      typeof (value as Record<string, unknown>).id === "number" &&
      typeof (value as Record<string, unknown>).title === "string"
    )
  }

  async function getPost(url: string): Promise<Post> {
    const res = await fetch(url)
    if (!res.ok) {
      throw new Error("HTTP " + res.status)
    }
    const data: unknown = await res.json()
    if (!isPost(data)) {
      throw new Error("unexpected shape")
    }
    return data
  }
  EOF
  tsc --noEmit post.ts && echo clean
```

```task
id: fetch-reveal-json
title: Reveal the body type
goal: |
  Still in `~/lab/the-dom-types/fetch`, write `probe.ts` with an `async` function that awaits `fetch("https://example.com")` into `res`, then assigns `res.json()` to a `const` typed `number`. Compile it and confirm the error names `Promise<any>` — proof the response body is untyped.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/fetch
hints:
  - 'Inside an `async` function, write `const body: number = res.json()`.'
  - 'The compile fails on purpose; capture the error.'
  - 'Grep the output for `Promise<any>`.'
checks:
  - name: The body type is Promise<any>
    run: cd /home/learner/lab/the-dom-types/fetch && tsc --noEmit probe.ts 2>&1 | grep -q 'Promise<any>' && echo ok
    expect: ok
solution: |
  cd ~/lab/the-dom-types/fetch
  cat > probe.ts <<'EOF'
  async function check() {
    const res = await fetch("https://example.com")
    const body: number = res.json()
  }
  EOF
  tsc --noEmit probe.ts 2>&1 | grep -q 'Promise<any>' && echo ok
```
