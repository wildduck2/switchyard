---
id: fetch-and-web-apis
title: fetch and the web APIs
summary: "`fetch` is typed `(input) => Promise<Response>`, and the `Response` carries the outcome of the request. `ok` is a `boolean`, `status` a `number` and `headers.get(name)` a `string | null`. The one place where the types stop helping is the body. `response.json()` returns `Promise<any>`, because nobody can know the shape of bytes from the network. That `any` is the point where type safety ends and validation must begin. This lesson reads the `Response` types, writes a typed `fetch` wrapper that narrows the body into a known shape, and places `fetch` among the other Web APIs that the `dom` lib describes."
minutes: 26
objectives:
  - "Read the types of `fetch`, `Response.ok`, `Response.status` and `Response.headers.get`"
  - "Explain why `response.json()` returns `Promise<any>`"
  - "Narrow the `any` from a response body into a known type before using it"
  - "Check `response.ok` before reading a body"
  - "Recognize other Web APIs that the `dom` lib provides, such as `URL` and `localStorage`"
sources:
  - title: "MDN: fetch"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Window/fetch
  - title: "MDN: Response"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Response
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
resources:
  - title: "MDN: Response.json"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Response/json
    kind: docs
    note: "Parses the body as JSON and resolves to its value. The result is untyped on purpose, and this lesson narrows it with a guard before use."
  - title: "MDN: URL"
    url: https://developer.mozilla.org/en-US/docs/Web/API/URL
    kind: reference
    note: "One of the other Web APIs that the `dom` lib types, a parsed URL with typed parts. This lesson mentions it as part of the wider set of Web APIs that `fetch` belongs to."
---

## fetch returns a Promise of a Response

`fetch` is a global that the `dom` lib declares, and current versions of Node provide it too. Its type is `(input, init?) => Promise<Response>`. Check the call and the fields of the `Response` at once:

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

Each error points at the name on its line, `call` at column 7 and the others at column 9 inside the function. Read the errors as a table of types:

- `fetch(...)` is a `Promise<Response>`. You `await` it, or call `.then` on it, to get the `Response`.
- `res.ok` is a `boolean`, `true` for a status from 200 to 299.
- `res.status` is a `number`, the HTTP code, such as `200` or `404`.
- `res.json()` is a `Promise<any>`. That is the body, and the one weak spot, which the next section covers.
- `res.headers.get("content-type")` is a `string | null`, because the header may not be present.

```quiz
id: fetch-promise-response
question: "What does `fetch(\"/data\")` return, before any `await`?"
options:
  - text: "`Promise<Response>`, because you await it to get the `Response` and then read the body from that"
    correct: true
  - "`Response`, because `fetch` waits for the network before it returns"
  - "`Promise<any>`, because `fetch` parses the body for you"
  - "`string`, because the response arrives as text"
explain: "`fetch` resolves to a `Response` object, so its type is `Promise<Response>`. The `Response` exposes `ok`, `status` and `headers`, and reading the body is a second async step, with `res.json()` or `res.text()`."
```

## response.json() is where types end

Every field above has a precise type except one, because `res.json()` resolves to `any`. That is on purpose. The bytes that come back from a server are unknown until they arrive. TypeScript has no way to know their shape, so it gives you `any`, the type that turns off checking. If you write `const user = await res.json()` and then the misspelled `user.naem`, the compiler says nothing, and you get `undefined` at runtime. The network is the boundary where compile-time knowledge stops.

The fix is to treat the body as `unknown` and validate it before use. Here is a typed wrapper that checks the status, takes the body as `unknown`, proves its shape with a type guard from [[type-guards-and-assertions]] and only then returns a typed value:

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

- **Check `res.ok` first.** A `404` still resolves the `fetch` promise, because `fetch` rejects only on a network failure, not on an HTTP error. So you must test `res.ok` or `res.status` yourself, or you will parse an error page as data.
- **Type the body as `unknown`, not `any`.** Assigning `await res.json()` to `const data: unknown` forces a check before any use, which is the opposite of the silent `any`.
- **Validate, then return.** The `isUser` guard narrows `unknown` to `User`, so the returned value is typed and checked. A full project uses a schema library instead of a hand-written guard, which [[runtime-validation]] covers.

```quiz
id: fetch-json-any
question: "`const user = await res.json()`. Why is `user.naem` (a typo) not caught by the compiler?"
options:
  - text: "The typo is missed because `res.json()` returns `Promise<any>`, and `any` turns off checking"
    correct: true
  - "The typo is caught, because the compiler checks every property name"
  - "The typo is missed because `res.json()` returns `Promise<unknown>`, which allows any property"
  - "The typo is missed because no language checks JSON keys"
explain: "The shape of the body is unknown at compile time, so `res.json()` is typed `any`, and the typo shows up only at runtime as `undefined`. Assigning the body to `unknown` instead and validating it with a guard restores safety. `any` accepts anything without a check, while `unknown` refuses every use until you prove the type."
```

## fetch is one of many Web APIs

`fetch` and `Response` are part of the larger set of Web APIs that the `dom` lib types, the same library that this module opened with. Here are a few that you will meet often, all typed with no setup:

- `URL` and `URLSearchParams` parse and build URLs with typed parts, such as `new URL(href).hostname` and `params.get("q")`.
- `localStorage` and `sessionStorage` are stores of string keys and values, and their `getItem` returns `string | null`.
- `FormData` is the collection of form fields, which [[typed-forms-and-events]] uses throughout.
- `AbortController` cancels a `fetch` through a typed `signal`.

The `dom` lib types all of them, but they do not all exist everywhere. Node 24 provides `fetch`, `URL`, `URLSearchParams`, `FormData` and `AbortController`, but not `localStorage` or `document`. That is another reason to match `lib` to the runtime, which [[typing-node]] takes up.

```mistakes
- **Assuming that `fetch` rejects on a `404`.** It resolves for any HTTP response, and only a network failure rejects. Check `res.ok` before reading the body.
- **Using `await res.json()` as `any`.** The result is unchecked. Assign it to `unknown`, and validate the shape before you touch it.
- **Reading the body twice.** A `Response` body is a stream that can be read once. Calling `res.json()` after `res.text()` rejects with `TypeError: Body is unusable: Body has already been read`. Read it once.
- **Forgetting that `headers.get` can return `null`.** A missing header returns `null`, not `""`. Guard it before using the string.
```

## Practice

```task
id: fetch-wrapper
title: Type a fetch wrapper
goal: |
  Work in `~/lab/the-dom-types/fetch`. Write `post.ts` with three parts:

  - an `interface Post { id: number; title: string }`
  - a type guard `isPost(value: unknown): value is Post`
  - an `async function getPost(url: string): Promise<Post>` that calls `fetch`, throws if `!res.ok`, reads the body into a `const data: unknown`, validates it with `isPost` and returns it

  One check runs `tsc --noEmit post.ts`, which must report no errors. Another looks for `data: unknown` and `isPost` in `post.ts`.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/fetch
hints:
  - 'The guard checks `typeof value === "object" && value !== null`, then the `id` and `title` fields.'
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
  Work in `~/lab/the-dom-types/fetch`. Write `probe.ts` with an `async` function that awaits `fetch("https://example.com")` into `res` and then assigns `res.json()` to a `const` typed `number`. Compile it. The error names `Promise<any>`, which shows that the response body is untyped.

  One check runs `tsc --noEmit probe.ts` and looks for `Promise<any>` in the output.
setup: |
  mkdir -p /home/learner/lab/the-dom-types/fetch
hints:
  - 'Inside an `async` function, write `const body: number = res.json()`.'
  - 'The compile fails on purpose, so read the error.'
  - 'Search the output for `Promise<any>` with `grep`.'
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
