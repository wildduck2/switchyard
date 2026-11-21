---
id: a-typed-fetch-wrapper
title: "A typed fetch wrapper"
summary: "Every method on the surface ends in the same four steps. It builds the URL, sends the request, checks the status and parses the JSON. So you write those steps once, in a single generic `request<T>` that the whole SDK calls. This lesson builds that wrapper around the global `fetch` and gives it a type parameter, so that the caller names the shape that they expect. The wrapper turns a status outside the 2xx range into a thrown error instead of a silent bad value. A mocked `fetch` tests it, so the lesson runs with no server at all."
minutes: 25
objectives:
  - "Wrap `fetch` in one `request<T>` that every method of the SDK delegates to"
  - "Use a type parameter so that the caller declares the shape of the response"
  - "Set the base URL, the default headers and the JSON body in one place"
  - "Turn a status outside 2xx into a thrown error instead of a returned bad value"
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
    note: "`true` for a 2xx status and `false` for any other. It is the one check that separates a good response from an error that the wrapper must throw."
  - title: "MDN: RequestInit"
    url: https://developer.mozilla.org/en-US/docs/Web/API/RequestInit
    kind: reference
    note: "The second argument of `fetch`, with fields such as `method`, `headers`, `body` and `signal`. These are the options that the wrapper fills in and passes on."
---

## One function behind every method

The surface from the last lesson has three methods, and a real SDK has thirty. Each one does the same four things. It builds a URL, calls `fetch`, checks whether the response succeeded and parses the JSON body. Writing that out thirty times gives you thirty chances to forget the status check. So the SDK has exactly one function that talks to the network, `request<T>`, and every method is a thin call to it.

The function has to serve every method, so it cannot know the type of the response in advance. That is what a *type parameter* is for. The caller supplies the shape, and the function returns a value of that type.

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

$ tsc --noEmit http.ts
```

These commands print nothing, so `http.ts` type-checks on its own, with no server in sight. Read it from the top.

- `request<T>` takes the base URL, a path and an options object that defaults to `{}`.
- It calls the global `fetch` with no import. `fetch`, `Response` and `Headers` are part of the runtime, and their types are in the default library of TypeScript.
- `method` defaults to `GET`.
- The headers always include `content-type: application/json`, and any headers that the caller passes are spread on top.
- The `body` goes through `JSON.stringify` when there is one. When there is none, it stays `undefined`, so a `GET` sends no body.

Then come the two lines that matter most. `if (!res.ok)` checks the status. `res.ok` is `true` only for a 2xx status, so a 404 or a 500 throws instead of returning. The last line parses the JSON and asserts that it is a `T`. That `as T` is a promise that the wrapper makes but does not keep, because at runtime the bytes could be anything. A later lesson makes the SDK keep it. For now, the type parameter is how the caller says what they expect.

## Testing without a server

To exercise the wrapper you need a `fetch` that answers. In a lesson, and in a real test suite, you do not stand up a server. You replace `globalThis.fetch` with a function that returns a `Response` built by hand. `Response` is a constructor that you call with `new`, so a mock takes a few lines.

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

$ tsc --noEmit --allowImportingTsExtensions demo.ts

$ tsx demo.ts
name: Ada
error: HTTP 404 for /users/999
```

The mock reads the URL and the method and returns a canned `Response`, a 200 with a JSON user for `/users/1` and a 404 for anything else. Assigning it to `globalThis.fetch` means that the `fetch` inside `request` now calls the mock.

- `tsc` prints nothing. The parameters of the mock, `input` and `init`, have no annotations, because TypeScript reads their types from the signature of `fetch`, which the mock is assigned to. `--allowImportingTsExtensions` lets `tsc` check a file that imports a value from `./http.ts` with its real extension. Without the flag, that import is TS5097. `tsx` runs the file with no flag.
- `name: Ada` comes from the first call. It parsed the user and read `.name`.
- `error: HTTP 404 for /users/999` comes from the second call. It hit the 404 branch, so `request` threw, and the `catch` printed the message.

Without the status check, the second call would reach `res.json()` with the body `not found`. That throws `SyntaxError: Unexpected token 'o', "not found" is not valid JSON`, which hides the real cause, a 404. Worse, when an error body happens to be valid JSON, the parse succeeds and the wrong object comes back typed as a `User`. The check turns every bad status into one clear error at the call site.

## The type parameter is a real promise to the caller

`request<User>(...)` returns a `Promise<User>`, so after the `await` the compiler treats the value as a `User` and checks every use of it.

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

$ tsc --noEmit --allowImportingTsExtensions err.ts
err.ts(5,20): error TS2339: Property 'age' does not exist on type 'User'.
```

`User` has no `age`, so line 5, column 20 is TS2339. That is the same catch at compile time that the surface gives, now flowing through the wrapper. The `as T` is the one place where the wrapper trusts the network, and that is exactly the gap that the validation lesson closes.

```quiz
id: tfw-type-parameter
question: "Why does `request` take a type parameter `<T>` instead of returning a fixed type?"
options:
  - text: "Each call names its own shape of response, because one wrapper serves every endpoint and cannot hard-code a single type"
    correct: true
  - "A type parameter makes the request faster, because the compiler optimizes generic functions"
  - "`fetch` requires a type parameter, because its return type is generic"
  - "It lets the wrapper validate the response at runtime, because `T` is checked against the JSON"
explain: "The wrapper is shared by every method, so it cannot hard-code one type of response. `<T>` lets each call name its own shape. It validates nothing, because types are erased before the code runs, and checking the data is a separate step at runtime."
```

```quiz
id: tfw-res-ok
question: "What does `if (!res.ok) throw ...` accomplish in the wrapper?"
options:
  - text: "It turns a status outside 2xx into an error thrown at the call site, because otherwise the error body would be parsed as if it were the expected type"
    correct: true
  - "It retries the request until it succeeds, because a failed status means a busy server"
  - "It checks that the response is valid JSON, because `ok` is false for a body that does not parse"
  - "It is required for `res.json()` to work, because `json()` reads `ok` first"
explain: "`res.ok` is `true` only for a 2xx status. Without the check, the body of a 404 would be parsed and cast to `T`. A body that is not JSON throws a confusing parse error, and a body that is JSON becomes a bad value that fails far from its cause. Throwing keeps the failure at the request."
```

```mistakes
- **Trusting `res.json()` without checking `res.ok`.** `fetch` does not reject on a 404 or a 500. It resolves with a response whose `ok` is `false`. Skip the status check, and you parse an error page as your success type.
- **Reading `as T` as validation.** The cast tells the compiler what to assume, and it runs no check. The bytes can be anything. Trust the return value of the wrapper only until the validation lesson.
- **Sending a JSON `content-type` on every request.** The wrapper sets `content-type: application/json` even on a `GET` with no body. Servers usually ignore it, but in a browser that header makes a cross-origin request send a CORS preflight first, an extra `OPTIONS` round trip. If the SDK runs in browsers, set the header only when there is a body.
- **Mocking `fetch` by editing the SDK.** The wrapper calls the global `fetch`, so a test replaces `globalThis.fetch` and leaves the code of the SDK alone. If you have to change the code to test it, the seam is in the wrong place.
```

## Practice

```task
id: tfw-build-request
title: Build the request wrapper
goal: |
  Work in `~/lab/a-typed-sdk-client/http`. Write `http.ts` that exports
  `async function request<T>(baseUrl: string, path: string): Promise<T>`.
  It calls `fetch(baseUrl + path)`, throws
  `new Error("status " + res.status)` when `res.ok` is false, and
  otherwise returns `(await res.json()) as T`.

  Each check writes a probe that replaces `globalThis.fetch` with a mock
  and runs it with `tsx`. In the first, the mock returns a 200 with
  `{ "value": 42 }`, and the probe expects `request` to resolve and print
  `42`. In the second, the mock returns a 500, and the probe expects
  `request` to throw and print `threw`.
setup: |
  mkdir -p /home/learner/lab/a-typed-sdk-client/http
hints:
  - "Write `const res = await fetch(baseUrl + path)`, and then `if (!res.ok) throw new Error(\"status \" + res.status)`."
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
