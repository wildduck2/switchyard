---
id: errors-auth-and-retries
title: "Errors, auth and retries"
summary: "A real SDK call does more than fetch and parse. It carries a token that the caller set once, it fails in ways that the caller needs to tell apart, and it retries the failures that are worth retrying. This lesson adds all three to the client. A token from the options set at creation becomes an `Authorization` header. A typed `ApiError` carries the status and the body, and a `catch` narrows it with `instanceof`, because the binding is `unknown`. A bounded retry loop repeats a `429` or a `5xx` a few times before it gives up and throws."
minutes: 30
objectives:
  - "Inject auth once, so that a token in the options of the client becomes an `Authorization` header on every call"
  - "Define a typed `ApiError` that carries the status, the path and the body"
  - "Narrow a caught error with `instanceof`, because the `catch` binding is `unknown`"
  - "Retry a `429` or a `5xx` a bounded number of times, and then throw"
  - "Keep the paths for success, auth and failure distinct in the one request function"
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
    note: "The standard status to retry. The loop repeats a 429 and any 5xx. It does not repeat another 4xx such as 404, which a retry cannot fix."
  - title: "MDN: Retry-After header"
    url: https://developer.mozilla.org/en-US/docs/Web/HTTP/Headers/Retry-After
    kind: reference
    note: "A server can say how long to wait before a retry. The loop here uses its own growing delay, and honoring `Retry-After` is the next refinement."
---

## Three jobs the request function has not done yet

The wrapper so far fetches, checks `res.ok` and, since the last lesson, validates. A production call does three more things.

- It authenticates. Most endpoints need a token, and the caller should supply it once, not on every call.
- It fails in ways that can be told apart. A `404`, a `401` and a dropped connection are different problems, and a `catch` block needs to tell them apart.
- It retries the failures that pass. A `429` or a `503` often succeeds a moment later, and the SDK should handle that, so that the caller does not have to.

All three live in the request function, and types shape all three. `client.ts` is the client with them added.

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

$ tsc --noEmit client.ts
```

These commands print nothing, so the client type-checks. Three pieces answer the three jobs.

- `ApiError` is a class that extends `Error`, with `status`, `path` and `body` as `readonly` fields. It is a failure that the caller can inspect, not a bare string. The constructor declares the fields with `public readonly` on its parameters, which is a parameter property. `tsx` runs it, but `node` on its own refuses it with `ERR_UNSUPPORTED_TYPESCRIPT_SYNTAX`, because a parameter property generates code.
- `ClientOptions` holds the `baseUrl`, an optional `token` and an optional `retries` count.
- `send` is a loop. It builds the headers, adding `authorization: Bearer <token>` only when a token is set, and fetches. It returns on success, retries a `429` or a `5xx` while attempts remain, and otherwise throws an `ApiError`.

## Auth, retries and the typed error in one run

One demo exercises all three. A mock fails twice with `503` and then succeeds, and it records the `authorization` header that it received. A second mock returns `404`, so the error path runs.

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

Read the output against the three jobs.

- `calls: 3` means that the first two `503` responses were retried and the third succeeded. The caller saw one success and never knew about the failures.
- `auth sent: Bearer secret-123` is the header that the last request carried. Every attempt sends the same headers, so the token set once in `options` rode all three requests.
- `final status: 200` is the response that `send` finally returned.
- `ApiError status: 404` and `ApiError body: no such user` come from the second mock. The `404` threw an `ApiError`, and the `catch` narrowed it with `instanceof` to read `.status` and `.body` off a typed value.

The `503` was retried and the `404` was not, because a missing user is still missing on a second try.

## Why the catch needs `instanceof`

That `instanceof ApiError` is not optional politeness, because the types force it. With the default settings of `tsc`, a `catch` binding is `unknown`, because anything can be thrown, an `Error`, a string or `null`. So you cannot read `.status` off it until you narrow it to a type that has one.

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

$ tsc --noEmit --allowImportingTsExtensions err.ts
err.ts(7,17): error TS18046: 'err' is of type 'unknown'.
```

TS18046 points at line 7, column 17, the `err` in `err.status`. `err` is `unknown`, so reading `.status` is a compile error. Narrowing with `instanceof ApiError` is what makes `.status` legal. It is the same narrowing that [[narrowing]] covers, now on a caught value, and it also separates the failures of your API from everything else that could land in the `catch`. A typed error, the subject of [[errors-and-result-types]], is useful only if the caller has to check its type, and `unknown` is the rule that makes them.

## What to retry, and what not to

The retry predicate is deliberate, `res.status === 429 || res.status >= 500`. A `429` means too many requests, so slow down, and a `5xx` means that the server failed. Both are often temporary, and both may succeed on a retry. A `4xx` such as `404`, `400` or `401` is a problem with the request itself, and retrying it sends the same broken call again.

The loop is also bounded by `attempt < retries`, so a server that is really down fails after a few tries instead of hanging forever. The delay of `5 * attempt` milliseconds spaces the retries out. It is tiny here so that the demo runs fast, and a real client waits much longer, often doubling the delay on each attempt. The last lesson packages this client, with the surface, the wrapper, the validation and this resilience, into something that installs with its types intact.

```quiz
id: ear-catch-unknown
question: "Why must you write `if (err instanceof ApiError)` before reading `err.status` in a `catch`?"
options:
  - text: "A `catch` binding has the type `unknown`, because any value can be thrown, so narrowing with `instanceof` is what gives `err` a type that has `.status`"
    correct: true
  - "`instanceof` is needed only when `strict` is off, because strict mode types the binding for you"
  - "`err.status` works without it, because `instanceof` only makes the read faster"
  - "The check is only style, because the `catch` binding is `any`"
explain: "TypeScript types a caught error as `unknown`, because a throw can carry anything. Reading a property off `unknown` is TS18046, and narrowing with `instanceof ApiError` is what makes `.status` reachable and safe."
```

```quiz
id: ear-retry-predicate
question: "The retry loop repeats on `res.status === 429 || res.status >= 500`. Why does it exclude a `404`?"
options:
  - text: "A `404` is a problem with the request, because the resource is not there, so a retry sends the same failing call and fails the same way"
    correct: true
  - "A `404` is not a real HTTP status, because only 2xx and 5xx are defined"
  - "A `404` response cannot be read with `res.text()`, because it has no body"
  - "A retry of a `404` always succeeds, because servers recover from a 404 at once"
explain: "A `429` or a `5xx` is often temporary, because the server is overloaded or failing and may recover. A `4xx` reflects the request itself. A missing resource stays missing on a retry, so retrying wastes time and hides the real error."
```

```mistakes
- **Passing the token on every call.** A `token` argument repeated across `getUser`, `listUsers` and `createUser` is noise and a place to forget it. Put it in the options of the client once, and let the request function add the header.
- **Throwing a bare string or a plain `Error`.** `throw "not found"` or `throw new Error("404")` loses the status and the body. A typed `ApiError` with fields lets the caller branch on `.status` instead of parsing a message.
- **Typing the catch binding yourself.** `catch (err: ApiError)` is TS1196, because a catch binding may be annotated only as `any` or `unknown`. Leave it unannotated, and narrow inside the block with `instanceof`.
- **Retrying everything, or retrying forever.** Retrying a `4xx` resends a broken request, and a loop with no bound hangs on a server that is down. Retry only a `429` or a `5xx`, and cap the attempts.
- **Retrying without a delay.** Hitting a `429` again at once makes the rate limit worse. Wait between attempts, with a fixed or growing delay, and in production honor a `Retry-After` header when the server sends one.
```

## Practice

```task
id: ear-typed-error
title: Throw and narrow a typed error
goal: |
  Work in `~/lab/a-typed-sdk-client/errors`. Write `client.ts` with two
  exports.

  - A class `ApiError extends Error` with a `readonly status: number`
    field. Its constructor takes `status` and calls
    `super("HTTP " + status)`.
  - `async function send(baseUrl: string, path: string): Promise<Response>`,
    which fetches, returns the response when `res.ok` is true and
    otherwise throws `new ApiError(res.status)`.

  Each check writes a probe that mocks `fetch` and runs it with `tsx`. In
  the first, the mock returns a 200, and the probe prints the status,
  `200`. In the second, the mock returns a 404, and the probe catches the
  error and prints `status 404` only after
  `if (err instanceof ApiError)`.
setup: |
  mkdir -p /home/learner/lab/a-typed-sdk-client/errors
hints:
  - "`export class ApiError extends Error { constructor(public readonly status: number) { super(\"HTTP \" + status) } }`."
  - "In `send`, write `if (res.ok) return res`, and then `throw new ApiError(res.status)`."
  - "In the catch, write `if (err instanceof ApiError) console.log(\"status\", err.status)`. Reading `err.status` without the check does not compile."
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
