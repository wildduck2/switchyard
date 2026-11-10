---
id: errors-auth-and-retries
title: "Errors, auth and retries"
summary: "A real SDK call does not just fetch and parse — it carries a token the caller set once, it fails in ways the caller needs to tell apart, and it retries the failures worth retrying; this lesson adds all three to the client: a token injected as an `Authorization` header from options set at creation, a typed `ApiError` carrying the status and body that a `catch` narrows with `instanceof` because the binding is `unknown`, and a bounded retry loop that repeats a `429` or `5xx` a few times before giving up and throwing."
minutes: 30
objectives:
  - "Inject auth once: a token in the client's options becomes an `Authorization` header on every call"
  - "Define a typed `ApiError` that carries the status, path and body"
  - "Narrow a caught error with `instanceof` — the `catch` binding is `unknown`, by design"
  - "Retry a `429` or `5xx` a bounded number of times, then throw"
  - "Keep success, auth, and failure paths distinct in the one request function"
sources:
  - title: "MDN: HTTP response status codes"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Status
  - title: "MDN: Authorization header"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Headers/Authorization
  - title: "TypeScript Handbook: Narrowing"
    url: https://www.typescriptlang.org/docs/handbook/2/narrowing.html
resources:
  - title: "MDN: 429 Too Many Requests"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Status/429
    kind: reference
    note: "The canonical retryable status. The retry loop repeats a 429 and any 5xx; it does not repeat a 4xx like 404, which will never succeed on a retry."
  - title: "MDN: Retry-After header"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Headers/Retry-After
    kind: reference
    note: "A server can say how long to wait before retrying. The loop here uses a fixed backoff; honoring Retry-After is the next refinement."
---

## Three jobs the request function has not done yet

The wrapper so far fetches, checks `res.ok`, and (since the last lesson) validates. A production call does three more things. It **authenticates** — most endpoints need a token, and the caller should supply it once, not on every call. It **fails in distinguishable ways** — a `404` and a `401` and a dropped connection are different problems, and a `catch` block needs to tell them apart. And it **retries** the transient failures — a `429` or a `503` often succeeds a moment later, and the SDK should handle that so the caller does not.

All three live in the request function, and all three are shaped by types. Here is the client with them added:

```console runnable
$ mkdir -p ~/lab/a-typed-sdk-client/resilient

$ cd ~/lab/a-typed-sdk-client/resilient

$ cat > client.ts <<'EOF'
export class ApiError extends Error {
  constructor(
    public readonly status: number,
    public readonly path: string,
    public readonly body: string,
  ) {
    super(`HTTP ${status} for ${path}`)
    this.name = "ApiError"
  }
}

export type ClientOptions = {
  baseUrl: string
  token?: string
  retries?: number
}

function sleep(ms: number): Promise<void> {
  return new Promise((resolve) => setTimeout(resolve, ms))
}

export async function send(options: ClientOptions, path: string): Promise<Response> {
  const retries = options.retries ?? 2
  const headers: Record<string, string> = { accept: "application/json" }
  if (options.token) {
    headers["authorization"] = `Bearer ${options.token}`
  }
  let attempt = 0
  while (true) {
    const res = await fetch(options.baseUrl + path, { headers })
    if (res.ok) return res
    const retryable = res.status === 429 || res.status >= 500
    if (retryable && attempt < retries) {
      attempt++
      await sleep(5 * attempt)
      continue
    }
    throw new ApiError(res.status, path, await res.text())
  }
}
EOF
```

Three pieces answer the three jobs. `ApiError` is a class extending `Error` with `status`, `path`, and `body` as `readonly` fields — a failure the caller can inspect, not a bare string. `ClientOptions` holds the `baseUrl`, an optional `token`, and an optional `retries` count. And `send` is a loop: it builds the headers (adding `Authorization: Bearer <token>` only when a token is set), fetches, returns on success, retries a `429` or `5xx` while attempts remain, and otherwise throws an `ApiError`. It type-checks:

```console
$ tsc --noEmit client.ts
```

## Auth, retries and the typed error in one run

One demo exercises all three. A mock fails twice with `503` and then succeeds, while recording the `Authorization` header it received; a second mock returns `404` so the error path runs:

```console runnable
$ cat > demo.ts <<'EOF'
import { send, ApiError, type ClientOptions } from "./client.ts"

const options: ClientOptions = { baseUrl: "https://api.example.com", token: "secret-123" }

async function retryDemo() {
  let calls = 0
  let sentAuth = ""
  globalThis.fetch = async (_input, init) => {
    calls++
    sentAuth = (init?.headers as Record<string, string>)?.authorization ?? ""
    if (calls < 3) return new Response("busy", { status: 503 })
    return new Response(JSON.stringify({ id: "1", name: "Ada" }), { status: 200 })
  }
  const res = await send(options, "/users/1")
  console.log("calls:", calls)
  console.log("auth sent:", sentAuth)
  console.log("final status:", res.status)
}

async function errorDemo() {
  globalThis.fetch = async () => new Response("no such user", { status: 404 })
  try {
    await send(options, "/users/999")
  } catch (err) {
    if (err instanceof ApiError) {
      console.log("ApiError status:", err.status)
      console.log("ApiError body:", err.body)
    } else {
      console.log("unknown error")
    }
  }
}

async function main() {
  await retryDemo()
  await errorDemo()
}
main()
EOF

$ tsx demo.ts
calls: 3
auth sent: Bearer secret-123
final status: 200
ApiError status: 404
ApiError body: no such user
```

Read the output against the three jobs. `calls: 3` — the first two `503`s were retried, the third succeeded, so the caller saw one success and never knew there were failures. `auth sent: Bearer secret-123` — the token set once in `options` rode every request as a header. And the `404` threw an `ApiError`, which the `catch` narrowed with `instanceof` to read `.status` and `.body` off a typed value. The `429`/`5xx` retried; the `404` did not, because a missing user will still be missing on a second try.

## Why the catch needs instanceof

That `instanceof ApiError` is not optional politeness — it is forced by the types. In TypeScript a `catch` binding is `unknown`, because anything can be thrown: an `Error`, a string, `null`. So you cannot read `.status` off it until you have narrowed to a type that has one:

```console runnable
$ cat > err.ts <<'EOF'
import { send, type ClientOptions } from "./client.ts"
const options: ClientOptions = { baseUrl: "https://api.example.com" }
async function main() {
  try {
    await send(options, "/users/1")
  } catch (err) {
    console.log(err.status)
  }
}
main()
EOF
```

```console
$ tsc --noEmit --allowImportingTsExtensions err.ts
err.ts(9,17): error TS18046: 'err' is of type 'unknown'.
```

`TS18046` — `err` is `unknown`, so `.status` is a compile error. The narrowing with `instanceof ApiError` — the same [[narrowing]] the course covered, now on a caught value — is what makes `.status` legal, and it is also what separates *your* API's failures from everything else that could land in the `catch`. A typed error, the subject of [[errors-and-result-types]], is only useful if the caller is made to check its type, and `unknown` is the rule that makes them.

## What to retry, and what not to

The retry predicate is deliberate: `res.status === 429 || res.status >= 500`. A `429` means "too many requests, slow down" and a `5xx` means the server faltered — both are transient, both may succeed on a retry. A `4xx` like `404`, `400`, or `401` is a problem with the request itself; retrying it just sends the same broken call again. The loop is also **bounded** — `attempt < retries` — so a server that is truly down fails after a few tries instead of hanging forever, and the backoff (`sleep(5 * attempt)`) spaces the retries out. The final lesson packages this client — the surface, the wrapper, the validation, and this resilience — into something installable with its types intact.

```quiz
id: ear-catch-unknown
question: "Why must you write `if (err instanceof ApiError)` before reading `err.status` in a `catch`?"
options:
  - text: "A `catch` binding has type `unknown`, since any value can be thrown; narrowing with `instanceof` is what gives `err` a type that has `.status`"
    correct: true
  - "`instanceof` is only needed when `strict` mode is off"
  - "`err.status` works without it, but `instanceof` makes it faster"
  - "The `catch` binding is `any`, so the check is purely stylistic"
explain: "TypeScript types a caught error as `unknown` because a throw can carry anything. Reading a property off `unknown` is an error (TS18046); narrowing with `instanceof ApiError` is what makes `.status` accessible and safe."
```

```quiz
id: ear-retry-predicate
question: "The retry loop repeats on `res.status === 429 || res.status >= 500`. Why does it exclude a `404`?"
options:
  - text: "A `404` is a problem with the request (the resource is not there); retrying sends the same failing call again, so it will fail the same way"
    correct: true
  - "A `404` is not a real HTTP status"
  - "`404` responses cannot be read with `res.text()`"
  - "Retrying a `404` would succeed, so it is unnecessary"
explain: "`429` and `5xx` are transient — the server is overloaded or faltering and may recover. A `4xx` reflects the request itself; a missing resource stays missing on a retry, so retrying wastes time and hides the real error."
```

```mistakes
- **Passing the token on every call.** A `token` argument repeated across `getUser`, `listUsers`, and `createUser` is noise and a place to forget it. Put it in the client's options once; the request function adds the header.
- **Throwing a bare string or a plain `Error`.** `throw "not found"` or `throw new Error("404")` loses the status and body. A typed `ApiError` with fields lets the caller branch on `.status` instead of parsing a message.
- **Typing the catch binding yourself.** `catch (err: ApiError)` is not allowed — TypeScript fixes the binding to `unknown` (or `any` under older settings). Narrow inside the block with `instanceof`; do not annotate the parameter.
- **Retrying everything, or retrying forever.** Retrying a `4xx` resends a broken request; an unbounded loop hangs on a server that is down. Retry only `429`/`5xx`, and cap the attempts.
- **Retrying without a delay.** Hammering a `429` immediately makes the rate limit worse. Back off between attempts — a fixed or growing `sleep` — and, in production, honor a `Retry-After` header when the server sends one.
```

```task
id: ear-typed-error
title: Throw and narrow a typed error
goal: |
  Work in `~/lab/a-typed-sdk-client/errors`. Create `client.ts` exporting a class `ApiError extends Error` with a `readonly status: number` field (its constructor takes `status` and calls `super("HTTP " + status)`), and `async function send(baseUrl: string, path: string): Promise<Response>` that fetches, returns the response when `res.ok`, and otherwise `throw new ApiError(res.status)`.

  One probe mocks a `200` and prints the response status (`200`). One probe mocks a `404`, catches the error, and — only after `if (err instanceof ApiError)` — prints `status 404`.
setup: |
  mkdir -p /home/learner/lab/a-typed-sdk-client/errors
hints:
  - "`export class ApiError extends Error { constructor(public readonly status: number) { super(\"HTTP \" + status) } }`."
  - "In `send`, `if (res.ok) return res` then `throw new ApiError(res.status)`."
  - "In the catch, `if (err instanceof ApiError) console.log(\"status\", err.status)` — reading `err.status` without the check will not compile."
checks:
  - name: a successful call returns the response
    run: 'cd /home/learner/lab/a-typed-sdk-client/errors && printf ''import { send } from "./client.ts"\nglobalThis.fetch = async () => new Response("ok", { status: 200 })\nasync function main() { const r = await send("http://x", "/p"); console.log(r.status) }\nmain()\n'' > _ok.ts && tsx _ok.ts'
    expect: "200"
  - name: a failed call throws a typed ApiError that narrows
    run: 'cd /home/learner/lab/a-typed-sdk-client/errors && printf ''import { send, ApiError } from "./client.ts"\nglobalThis.fetch = async () => new Response("nope", { status: 404 })\nasync function main() { try { await send("http://x", "/p") } catch (err) { if (err instanceof ApiError) console.log("status", err.status) } }\nmain()\n'' > _bad.ts && tsx _bad.ts'
    expect: "status 404"
solution: |
  cd ~/lab/a-typed-sdk-client/errors
  cat > client.ts <<'EOF'
  export class ApiError extends Error {
    constructor(public readonly status: number) {
      super("HTTP " + status)
      this.name = "ApiError"
    }
  }
  export async function send(baseUrl: string, path: string): Promise<Response> {
    const res = await fetch(baseUrl + path)
    if (res.ok) return res
    throw new ApiError(res.status)
  }
  EOF
  printf 'import { send, ApiError } from "./client.ts"\nglobalThis.fetch = async () => new Response("nope", { status: 404 })\nasync function main() { try { await send("http://x", "/p") } catch (err) { if (err instanceof ApiError) console.log("status", err.status) } }\nmain()\n' > _bad.ts
  tsx _bad.ts
```
