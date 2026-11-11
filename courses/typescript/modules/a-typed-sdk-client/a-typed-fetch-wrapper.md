---
id: a-typed-fetch-wrapper
title: "A typed fetch wrapper"
summary: "Every method on the surface ends in the same four steps — build the URL, send the request, check the status, parse the JSON — so you write them once, in a single generic `request<T>` that the whole SDK calls. This lesson builds that wrapper around the global `fetch`, gives it a type parameter so the caller names the shape they expect, turns a non-2xx response into a thrown error instead of a silent bad value, and tests it against a mocked `fetch` so the lesson runs with no server at all."
minutes: 25
objectives:
  - "Wrap `fetch` in one `request<T>` that every SDK method delegates to"
  - "Use a type parameter so the caller declares the response shape"
  - "Set the base URL, default headers, and JSON body in one place"
  - "Turn a non-2xx status into a thrown error, not a returned bad value"
  - "Test the wrapper by replacing `globalThis.fetch` with a mock"
sources:
  - title: "MDN: Response"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Response
  - title: "TypeScript Handbook: Generics"
    url: https://www.typescriptlang.org/docs/handbook/2/generics.html
  - title: "MDN: Response.json()"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Response/json
resources:
  - title: "MDN: Response.ok"
    url: https://developer.mozilla.org/en-US/docs/Web/API/Response/ok
    kind: reference
    note: "`true` for a 2xx status, `false` otherwise. The one check that separates a good response from an error the wrapper must throw on."
  - title: "MDN: RequestInit"
    url: https://developer.mozilla.org/en-US/docs/Web/API/RequestInit
    kind: reference
    note: "The second argument to `fetch` — method, headers, body, signal. The options the wrapper fills in and forwards."
---

## One function behind every method

The surface from the last lesson has three methods, and a real SDK has thirty. Each one does the same four things: build a URL, call `fetch`, check whether the response succeeded, and parse the JSON body. Writing that out thirty times is thirty chances to forget the status check. So the SDK has exactly one function that talks to the network — `request<T>` — and every method is a thin call to it.

The function needs to serve any method, which means it cannot know the response type in advance. That is what a **type parameter** is for: the caller supplies the shape, and the function returns it.

```console runnable
$ mkdir -p ~/lab/a-typed-sdk-client/wrapper

$ cd ~/lab/a-typed-sdk-client/wrapper

$ cat > http.ts <<'EOF'
export type RequestOptions = {
  method?: string
  body?: unknown
  headers?: Record<string, string>
}

export async function request<T>(
  baseUrl: string,
  path: string,
  options: RequestOptions = {},
): Promise<T> {
  const res = await fetch(baseUrl + path, {
    method: options.method ?? "GET",
    headers: { "content-type": "application/json", ...options.headers },
    body: options.body === undefined ? undefined : JSON.stringify(options.body),
  })
  if (!res.ok) {
    throw new Error(`HTTP ${res.status} for ${path}`)
  }
  return (await res.json()) as T
}
EOF
```

Read it top to bottom. `request<T>` takes the base URL, a path, and an options object that defaults to `{}`. It calls the global `fetch` — no import needed; `fetch`, `Response`, and `Headers` are part of the runtime and part of TypeScript's default library. The `method` defaults to `GET`. The headers always include `content-type: application/json` and spread any the caller added on top. The `body` is `JSON.stringify`-ed, unless there is none, in which case it stays `undefined` so a `GET` sends no body.

Then the two lines that matter most. `if (!res.ok)` checks the status: `res.ok` is `true` only for a 2xx, so a 404 or 500 throws instead of returning. And the last line parses the JSON and asserts it is a `T`. That `as T` is a promise the wrapper is making, not keeping — at runtime the bytes could be anything; a later lesson makes the SDK keep it. For now, the type parameter is how the caller says what they expect.

It type-checks on its own, with no server in sight:

```console
$ tsc --noEmit http.ts
```

## Testing without a server

To exercise the wrapper you need a `fetch` that answers. In a lesson — and in a real test suite — you do not stand up a server; you replace `globalThis.fetch` with a function that returns a `Response` you built by hand. `Response` is a constructor you can call directly, so a mock is a few lines:

```console runnable
$ cat > demo.ts <<'EOF'
import { request } from "./http.ts"

globalThis.fetch = async (input, init) => {
  const url = String(input)
  const method = init?.method ?? "GET"
  if (method === "GET" && url.endsWith("/users/1")) {
    return new Response(
      JSON.stringify({ id: "1", name: "Ada", email: "ada@example.com" }),
      { status: 200 },
    )
  }
  return new Response("not found", { status: 404 })
}

type User = { id: string; name: string; email: string }

async function main() {
  const user = await request<User>("https://api.example.com", "/users/1")
  console.log("name:", user.name)
  try {
    await request<User>("https://api.example.com", "/users/999")
  } catch (err) {
    console.log("error:", (err as Error).message)
  }
}
main()
EOF
```

The mock inspects the URL and method and returns a canned `Response`: a 200 with a JSON user for `/users/1`, a 404 for anything else. Assigning it to `globalThis.fetch` means the `fetch` inside `request` now calls the mock. Notice the mock's parameters `input` and `init` need no annotations — TypeScript reads their types from the `fetch` signature it is being assigned to. Run it:

```console
$ tsx demo.ts
name: Ada
error: HTTP 404 for /users/999
```

The first call parsed the user and read `.name`. The second hit the 404 branch, so `request` threw, and the `catch` printed the message. The status check turned a bad response into an exception at the call site, instead of a parse of `"not found"` that would have failed later.

## The type parameter is a real promise to the caller

`request<User>(...)` returns a `Promise<User>`, so after the `await` the compiler treats the value as a `User` and checks every use of it:

```console runnable
$ cat > err.ts <<'EOF'
import { request } from "./http.ts"
type User = { id: string; name: string; email: string }
async function main() {
  const user = await request<User>("https://api.example.com", "/users/1")
  console.log(user.age)
}
main()
EOF
```

```console
$ tsc --noEmit --allowImportingTsExtensions err.ts
err.ts(5,20): error TS2339: Property 'age' does not exist on type 'User'.
```

`age` is not on `User`, so `TS2339` — the same compile-time catch the surface gives, now flowing through the wrapper. (The `--allowImportingTsExtensions` flag lets `tsc` type-check a file that imports a value from `./http.ts` by its real extension; `tsx` runs it without the flag.) The `as T` is the one place the wrapper trusts the network, and that is exactly the seam the validation lesson closes.

```quiz
id: tfw-type-parameter
question: "Why does `request` take a type parameter `<T>` instead of returning a fixed type?"
options:
  - text: "One wrapper serves every endpoint, each with a different response shape; the caller supplies `T` so the result is typed per call"
    correct: true
  - "A type parameter makes the network request faster"
  - "`fetch` requires a type parameter to compile"
  - "It lets the wrapper validate the response at runtime"
explain: "The wrapper is shared by every method, so it cannot hard-code one response type. `<T>` lets each call name its own shape. (It does not validate anything — that is a separate, runtime step.)"
```

```quiz
id: tfw-res-ok
question: "What does `if (!res.ok) throw ...` accomplish in the wrapper?"
options:
  - text: "It turns a non-2xx response into a thrown error at the call site, instead of parsing an error body as if it were the expected type"
    correct: true
  - "It retries the request until it succeeds"
  - "It checks that the response is valid JSON"
  - "It is required for `res.json()` to work"
explain: "`res.ok` is `true` only for a 2xx status. Without the check, a 404's body would be parsed and cast to `T`, producing a bad value that fails far from its cause. Throwing keeps the failure at the request."
```

```mistakes
- **Trusting `res.json()` without checking `res.ok`.** `fetch` does not reject on a 404 or 500 — it resolves with a response whose `ok` is `false`. Skip the status check and you parse an error page as your success type.
- **Reading `as T` as validation.** The cast tells the compiler what to assume; it runs no check. The bytes can be anything. Treat the wrapper's return as trusted only until the validation lesson, then stop.
- **Setting a JSON `content-type` on a request with no body.** Harmless here, but be deliberate: a `GET` sends no body, so `JSON.stringify(undefined)` must not become the string `\"undefined\"`. The wrapper guards that by leaving `body` undefined.
- **Mocking `fetch` by editing the SDK.** The wrapper calls the global `fetch`; a test replaces `globalThis.fetch`, not the SDK's code. If you have to change the code to test it, the seam is in the wrong place."
```

```task
id: tfw-build-request
title: Build the request wrapper
goal: |
  Work in `~/lab/a-typed-sdk-client/http`. Create `http.ts` exporting `async function request<T>(baseUrl: string, path: string): Promise<T>` that calls `fetch(baseUrl + path)`, throws `new Error("status " + res.status)` when `res.ok` is false, and otherwise returns `(await res.json()) as T`.

  Two probes replace `globalThis.fetch` with a mock: one returns a 200 with `{ "value": 42 }` and expects `request` to resolve and print `42`; one returns a 500 and expects `request` to throw, printing `threw`.
setup: |
  mkdir -p /home/learner/lab/a-typed-sdk-client/http
hints:
  - "`const res = await fetch(baseUrl + path)` then `if (!res.ok) throw new Error(\"status \" + res.status)`."
  - "Return `(await res.json()) as T` on the success path."
  - "The mock builds a response with `new Response(JSON.stringify(data), { status: 200 })`."
checks:
  - name: a 200 response resolves to the typed body
    run: 'cd /home/learner/lab/a-typed-sdk-client/http && printf ''import { request } from "./http.ts"\nglobalThis.fetch = async () => new Response(JSON.stringify({ value: 42 }), { status: 200 })\nasync function main() { const r = await request<{ value: number }>("http://x", "/n"); console.log(r.value) }\nmain()\n'' > _ok.ts && tsx _ok.ts'
    expect: "42"
  - name: a 500 response makes request throw
    run: 'cd /home/learner/lab/a-typed-sdk-client/http && printf ''import { request } from "./http.ts"\nglobalThis.fetch = async () => new Response("err", { status: 500 })\nasync function main() { try { await request("http://x", "/n"); console.log("no throw") } catch { console.log("threw") } }\nmain()\n'' > _bad.ts && tsx _bad.ts'
    expect: threw
solution: |
  cd ~/lab/a-typed-sdk-client/http
  cat > http.ts <<'EOF'
  export async function request<T>(baseUrl: string, path: string): Promise<T> {
    const res = await fetch(baseUrl + path)
    if (!res.ok) throw new Error("status " + res.status)
    return (await res.json()) as T
  }
  EOF
  printf 'import { request } from "./http.ts"\nglobalThis.fetch = async () => new Response(JSON.stringify({ value: 42 }), { status: 200 })\nasync function main() { const r = await request<{ value: number }>("http://x", "/n"); console.log(r.value) }\nmain()\n' > _ok.ts
  tsx _ok.ts
```
