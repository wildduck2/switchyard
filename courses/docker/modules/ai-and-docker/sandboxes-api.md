---
id: sandboxes-api
title: The Sandboxes API and SDK
summary: "Drive cloud sandboxes from your own code with the TypeScript SDK and the REST API underneath it. Install the real @docker/sandboxes 0.51.0 in an offline container, answer its requests with a stand-in, and read every request it sends: the create body a kit launch builds, the two endpoints and two tokens, etags on every change, idempotency keys on every retry. Then cover the whole surface: sign-in with OAuth, a PAT or a bearer token; kits, images and sizes; states, waiters and deletion; timeouts and resume; processes, files and ports; secrets, volumes, snapshots and clones; network policy, MCP and SSH; errors, retries, quotas and lists."
minutes: 80
objectives:
  - Install the SDK, sign in with OAuth, a PAT, a bearer token or a token provider, and explain what each one sends where
  - Launch a bundled kit or create a sandbox from an image, size it, and map every launch option to the create request it becomes
  - Follow a sandbox through its states with waiters, stop, start and delete it with fresh etags, and read what a 202, a 204, a 404 and a 412 mean
  - Run commands with processes.run, start and connect, exec and signals, and move files in and out through the sandbox's own endpoint
  - Publish ports, store secrets, attach volumes and policies, take snapshots, and set timeouts and automatic resume
  - Classify errors by class and code, and retry creates without duplicates using idempotency keys and maxRetries
sources:
  - title: Docker Sandboxes API and SDK
    url: https://docs.docker.com/ai/sandboxes-api/
  - title: Install the Docker Sandboxes SDK
    url: https://docs.docker.com/ai/sandboxes-api/install/
  - title: Run your first cloud sandbox
    url: https://docs.docker.com/ai/sandboxes-api/get-started/
  - title: API concepts
    url: https://docs.docker.com/ai/sandboxes-api/concepts/
  - title: Authentication and authorization
    url: https://docs.docker.com/ai/sandboxes-api/authentication/
  - title: Errors and retries
    url: https://docs.docker.com/ai/sandboxes-api/errors/
  - title: Compute sizes and limits
    url: https://docs.docker.com/ai/sandboxes-api/limits/
  - title: SDK cookbook
    url: https://docs.docker.com/ai/sandboxes-api/cookbook/
  - title: "Sandboxes API reference, the specification this lesson quotes as (from the spec)"
    url: https://docs.docker.com/reference/api/sandboxes/latest/
resources:
  - title: "@docker/sandboxes on npm"
    url: https://www.npmjs.com/package/@docker/sandboxes
    kind: tool
    note: "The TypeScript SDK. The lesson runs version 0.51.0, and its README is quoted as \"(from the README)\"."
  - title: "Community kit catalog"
    url: https://github.com/docker/sbx-kits-contrib
    kind: reference
    note: "Kits beyond the SDK's bundled eight, and the v2 artifact format in spec/types.go."
---

The `sbx` CLI from the last lessons runs sandboxes for a person at a terminal. The Sandboxes API is for programs. A CI job, a web app or an agent platform calls it to create cloud sandboxes, run commands in them, move files, and clean up afterward. Docker ships a TypeScript SDK, `@docker/sandboxes`, and documents the REST API underneath it. Both are marked experimental:

> The Docker Sandboxes API and SDK are experimental. Features, interfaces, and behavior may change.

(from the docs)

The API only works with a Docker Agentic Platform subscription, and compute is billed. So this lesson doesn't call Docker. It installs the real SDK in a container with no network, gives it a `fetch` function that answers instead of Docker, and shows you every request the SDK sends. The requests are real SDK output. The replies are the stand-in's, and where one matters, the lesson says so.

## The lab: the real SDK, offline

The SDK needs Node.js 20 or later. Nothing else: "You don't need the Docker CLI to use the SDK" (from the docs). The lab uses the `node:22-slim` image, so nothing is installed on the node itself.

Make a project folder and install the SDK into it. The install is the only step with network access:

```console runnable
$ mkdir -p /home/learner/lab/sdkapp && cd /home/learner/lab/sdkapp
$ printf '{"type":"module","private":true}\n' > package.json
$ docker run --rm -v /home/learner/lab/sdkapp:/app -w /app node:22-slim npm install --no-audit --no-fund @docker/sandboxes@0.51.0
added 20 packages in 5s
…
$ cat package.json
{"type":"module","private":true,"dependencies":{"@docker/sandboxes":"^0.51.0"}}
```

- `"type":"module"` makes `.mjs` and `.js` files ES modules, so `import` and top-level `await` work. The docs' tutorial does the same with `npm pkg set type=module`.
- `-v ~/lab/sdkapp:/app -w /app` puts the project in the container, so `node_modules` lands on the node and later runs reuse it.
- `@docker/sandboxes@0.51.0` pins the version this lesson was written against. The package is young, and "Features, interfaces, and behavior may change" (from the docs).
- The `…` stands for npm's notice about a newer npm.

`npm ls --all` shows what came with it:

```console runnable
$ docker run --rm -v /home/learner/lab/sdkapp:/app -w /app node:22-slim npm ls --all
app@ /app
`-- @docker/sandboxes@0.51.0
  +-- @bufbuild/protobuf@2.15.0
  …
  +-- jose@6.2.12
  +-- openapi-fetch@0.17.0
  | `-- openapi-typescript-helpers@0.1.0
  +-- p-retry@7.1.0
  | `-- is-network-error@1.3.2
  +-- undici@6.28.1
  `-- ws@8.22.0
  …
```

- `openapi-fetch` sends the REST requests, typed from the OpenAPI spec.
- `p-retry` runs the SDK's automatic retries.
- `jose` reads the expiry in a JWT access token, so the SDK knows when to renew it.
- `ws` carries process sessions over WebSockets.
- `@bufbuild/protobuf` decodes typed error details.

### A stand-in for Docker

Every `Sandboxes` client accepts a `fetch` option: a function with the same shape as the global `fetch`. The SDK sends every management request through it. For requests to a sandbox's own endpoint, it builds a second client with `endpointClientFactory`. The lab passes its own function to both, so no request leaves the container.

Save this as `~/lab/sdkapp/lab.mjs`. The tasks at the end use the same file.

```js
// A stand-in for Docker Cloud Sandboxes. It answers every request the SDK
// sends, inside this container, and appends each one to requests.jsonl.
import { appendFileSync, writeFileSync } from 'node:fs';
import { Sandboxes } from '@docker/sandboxes';

export const requests = [];
const log = new URL('./requests.jsonl', import.meta.url);
writeFileSync(log, '');

// LAB_UNAVAILABLE=n: the next n creates get 503. LAB_DENIED=1: creates get 403.
let unavailable = Number(process.env.LAB_UNAVAILABLE ?? 0);
let lastId = 1;
let lastProcess = 0;
const boxes = new Map([['sbx_01lab', { status: 'running', version: 3, displayName: 'ci-runner', imageRef: 'node:22', resources: { cpus: 2, memoryMib: '4096' } }]]);
const host = (uid) => `${uid.replace('_', '-')}.sandboxes.example`;
const view = (uid) => {
  const b = boxes.get(uid);
  return { name: `sandboxes/${uid}`, uid, displayName: b.displayName, core: {
    status: b.status, createdAt: '2026-09-29T08:00:00Z', etag: `"${b.version}"`, imageRef: b.imageRef, resources: b.resources,
    endpoint: { uri: `https://${host(uid)}/api`, protocol: 'http', credentialAudience: host(uid), sandbox: `sandboxes/${uid}`, sandboxUid: uid, apiVersion: 'v1',
      capabilities: ['createProcess', 'exec', 'getProcess', 'listProcesses', 'readOutput', 'list', 'readFile', 'writeFile', 'stat', 'mkdir', 'remove', 'upload', 'download'],
      authentication: { scheme: 'scopedBearer', defaultTtl: '300s', maxTtl: '300s' } } } };
};
const settles = { creating: 'running', starting: 'running', stopping: 'stopped' };
const refuse = (status, code, message) => [status, { code, message: `lab stand-in: ${message}` }];
const chunk = (stream, text) => ({ stream, data: Buffer.from(text).toString('base64'), streamSequence: '1' });
const run = (cmd) => {
  const argv = JSON.stringify(cmd);
  if (argv === '["npm","test"]' || argv === '["sh","-c","npm test"]') return [chunk('stdout', 'tests 42, pass 41, fail 1\n'), 1];
  if (cmd[0] === 'echo') return [chunk('stdout', cmd.slice(1).join(' ') + '\n'), 0];
  if (cmd[0] === 'printenv') return [chunk('stdout', 'nightly\n'), 0];
  return [chunk('stderr', `no program named ${JSON.stringify(cmd[0])}\n`), 127];
};

function answer(method, path, url, headers, body) {
  if (path === '/v1/sandboxes' && method === 'POST') {
    if (process.env.LAB_DENIED === '1') return refuse(403, 'permissionDenied', 'this account has no Cloud Sandboxes access');
    if (unavailable > 0) { unavailable -= 1; return refuse(503, 'unavailable', 'no capacity right now'); }
    const uid = `sbx_0${++lastId}lab`;
    boxes.set(uid, { status: 'creating', version: 1, displayName: body.displayName, imageRef: body.imageRef ?? 'docker/sandbox-templates:shell-docker', resources: body.resources });
    return [202, view(uid)];
  }
  const [, uid, action] = path.match(/^\/v1\/sandboxes\/([^/]+)\/?(.*)$/) ?? [];
  const b = boxes.get(uid);
  if (uid && !b) return method === 'DELETE' ? [204] : refuse(404, 'notFound', 'no such sandbox');
  if (uid && action === '' && method === 'GET') {
    if (b.status === 'deleting') { boxes.delete(uid); return refuse(404, 'notFound', 'no such sandbox'); }
    if (settles[b.status]) { b.status = settles[b.status]; b.version += 1; }
    return [200, view(uid)];
  }
  if (uid && action === 'endpoint-credentials') return [200, { token: 'endpoint-labtoken', expireTime: new Date(Date.now() + 600_000).toISOString(), permissions: body.permissions, sandbox: `sandboxes/${uid}`, audience: host(uid) }];
  if (uid && (action === 'stop' || action === 'start' || (action === '' && method === 'DELETE'))) {
    if (!headers.get('if-match')) return refuse(428, 'failedPrecondition', 'If-Match is required');
    if (headers.get('if-match') !== `"${b.version}"`) return refuse(412, 'failedPrecondition', 'etag mismatch');
    if (action === 'stop' && b.status !== 'running') return refuse(409, 'failedPrecondition', `the sandbox is ${b.status}`);
    if (action === 'start' && b.status !== 'stopped') return refuse(409, 'failedPrecondition', `the sandbox is ${b.status}`);
    if (method === 'DELETE' && b.status === 'running' && url.searchParams.get('force') !== 'true') return refuse(409, 'failedPrecondition', 'the sandbox is running; set force to delete it');
    if (method === 'DELETE' && b.status === 'stopped') { boxes.delete(uid); return [204]; }
    b.status = { stop: 'stopping', start: 'starting', '': 'deleting' }[action]; b.version += 1;
    return [202, view(uid)];
  }
  if (path === '/v1/processes' && method === 'POST') {
    lastProcess += 1;
    return [201, { name: `processes/p_0${lastProcess}lab`, uid: `p_0${lastProcess}lab`, pid: 40 + lastProcess, state: 'running', lastStreamSequence: '0', receiptKind: 'fresh', label: `p_0${lastProcess}lab` }];
  }
  if (/^\/v1\/processes\/[^/]+\/output$/.test(path)) {
    const [out, exitCode] = run(requests.findLast((r) => r.path === '/v1/processes').body.cmd);
    return [200, { chunks: [out], nextResumeFrom: '1', exited: { exitCode } }];
  }
  return refuse(404, 'notFound', 'this route is not in the stand-in');
}

async function fetch(input, init) {
  const req = input instanceof Request ? input : new Request(input, init);
  const url = new URL(req.url);
  const path = url.pathname.replace(/^\/(sandboxes|api)/, '');
  const text = req.body ? await req.text() : '';
  const body = req.headers.get('content-type')?.includes('json') && text ? JSON.parse(text) : undefined;
  const [status, reply] = answer(req.method, path, url, req.headers, body);
  const record = { method: req.method, host: url.hostname, path, query: Object.fromEntries(url.searchParams),
    idempotencyKey: req.headers.get('idempotency-key') ?? undefined, ifMatch: req.headers.get('if-match') ?? undefined, body: structuredClone(body), status };
  for (const kit of record.body?.kits ?? []) kit.artifact.inline = `<${kit.artifact.inline.length} characters of base64>`;
  requests.push(record);
  appendFileSync(log, JSON.stringify(record) + '\n');
  return new Response(status === 204 ? null : JSON.stringify(reply), { status, headers: { 'content-type': 'application/json' } });
}

export const client = new Sandboxes({ accessToken: 'labtoken', transportRetries: 'none', fetch,
  endpointClientFactory: () => ({ fetch, transportRetries: 'none' }) });
```

What each part does:

- **The sandboxes.** `boxes` starts with one: `sbx_01lab`, running, at version 3. Each create adds `sbx_02lab`, `sbx_03lab` and so on, in `creating`.
- **`view(uid)`** builds the resource the real API returns: `name`, `uid`, `displayName`, and a `core` with `status`, `etag`, `imageRef`, `resources` and `endpoint`. The endpoint's `uri` is the sandbox's own API, a different host from the management API. `capabilities` lists the operations it serves.
- **`settles`** moves a sandbox on by one step each time it's read: `creating` and `starting` become `running`, `stopping` becomes `stopped`. The version goes up with every change, so the etag changes too.
- **`answer()`** is the routing. Creates obey `LAB_UNAVAILABLE` and `LAB_DENIED`. Stop, start and delete require an `If-Match` header that matches the current etag, the way the real API does. A running sandbox is only deleted with `force=true`. A stopped one is deleted at once with 204.
- **`run(cmd)`** plays the commands. The argument vector must match exactly: `["npm","test"]` (or `["sh","-c","npm test"]`) prints a result and exits 1, `echo` echoes, `printenv` prints `nightly`, and anything else gets exit code 127 with a message the stand-in made up.
- **`fetch()`** is what the SDK calls. It reads the request, asks `answer()`, and appends a record to `requests.jsonl`: method, host, path, query, the `Idempotency-Key` and `If-Match` headers, the JSON body and the status. A kit's artifact is long, so the record shows only its length.
- **The client.** `accessToken: 'labtoken'` is a fixed bearer token, so no sign-in is attempted. `transportRetries: 'none'` is required with a custom fetch: "Custom fetch implementations and borrowed clients require `transportRetries: 'none'`" (from the README). `endpointClientFactory` makes sandbox-endpoint requests use the same `fetch`.

Every program in this lesson imports `client` from `lab.mjs`, or builds its own client the same way. A small script runs them, offline:

```console runnable
$ cat > run.sh <<'EOF'
#!/bin/sh
# ./run.sh FILE [docker run options]: run FILE with Node 22, offline.
f=$1; shift
exec docker run --rm --network none "$@" -v /home/learner/lab/sdkapp:/app -w /app node:22-slim node "$f"
EOF
$ chmod +x run.sh
```

- `--network none` gives the container a loopback interface only. If the SDK tried to reach Docker, it would fail.
- Options after the file name go to `docker run`, so `./run.sh retry.mjs -e LAB_UNAVAILABLE=2` passes an environment variable to the program.

Some examples in this lesson use a second stand-in that prints each request as it goes. Lines starting with `>` are what the SDK sent, and lines starting with `<` are the stand-in's reply. Long replies are cut at 160 characters and end in `…`. Those examples show the SDK calls they made, not the handler that played the service.

## The docs' first program, line by line

The tutorial in the docs creates a sandbox from the bundled `shell` kit, runs `echo` in it, and deletes it. It's short, and every line matters:

```typescript
import { oauth, Sandboxes } from '@docker/sandboxes';

const client = new Sandboxes({
  auth: oauth({
    onVerification({ verificationUriComplete, verificationUri, userCode }) {
      console.log(`Open ${verificationUriComplete ?? verificationUri}`);
      console.log(`Verification code: ${userCode}`);
    },
  }),
});

try {
  const sandbox = await client.kits.launchAndWait('shell');
  console.log('Sandbox:', sandbox.name);

  const result = await sandbox.processes.run(
    { args: ['echo', 'Hello from Docker Sandboxes'] },
    { timeoutMs: 300_000 },
  );
  console.log(result.stdout.trim());

  const latest = await sandbox.refresh();
  const deleting = await latest.delete({ force: true });
  await deleting?.waitUntilDeleted();
  console.log('Deleted', sandbox.name);
} finally {
  await client.close();
}
```

(from the docs)

1. **`new Sandboxes({ auth: oauth(...) })`** makes a client that signs in through the browser. `onVerification` gets a URL and a code to show the person. `verificationUriComplete` already has the code in it, so it's preferred when present.
2. **`client.kits.launchAndWait('shell')`** creates a sandbox from the bundled `shell` kit and waits until it's `running`. It uses the default size, `small`: 2 CPUs and 4 GiB.
3. **`sandbox.name`** is the resource name, `sandboxes/<uid>`. The server assigns it, and you use it to find the sandbox again.
4. **`processes.run({ args }, { timeoutMs: 300_000 })`** runs one program with its arguments and collects its output. The timeout bounds the whole run to five minutes.
5. **`result.stdout`** is the output as text. `result.exitCode` has the exit status, which this program doesn't check. A real program should.
6. **`sandbox.refresh()`** reads the sandbox again. The handle from step 2 carries the etag it was read with, and `delete` sends that etag. Reading first makes sure it's current.
7. **`latest.delete({ force: true })`** deletes it. `force` "permits deletion while the sandbox is running" (from the docs). It returns a handle to the sandbox in `deleting`, or `undefined` if the server answered 204 because it was already gone. That's what the `?.` is for.
8. **`waitUntilDeleted()`** waits until deletion is done.
9. **`client.close()`** in `finally` releases the client's local resources. It doesn't delete anything: "Closing the client doesn't delete the sandbox" (from the docs).

The tutorial runs it with `npx tsx index.ts`, which runs TypeScript without a build step. If it stops after printing the sandbox name, "retrieve the sandbox with `client.get(name)` and delete it when you're finished" (from the docs). A sandbox left behind keeps counting against your quota and bill.

## Two APIs and two tokens

A sandbox has two addresses:

| Endpoint | Use it to |
| --- | --- |
| Management API at `https://connect.docker.com/sandboxes` | Create, inspect, and delete sandboxes and manage related resources. |
| Sandbox API at the returned `core.endpoint.uri` | Run processes and read or write files inside that sandbox. |

(from the docs)

Here's what that means on the wire. This program reads a sandbox and runs a Python one-liner in it, against the printing stand-in:

```js
const sandbox = await client.get('sandboxes/sbx_01lab');
const result = await sandbox.processes.run({ args: ['python', '-c', 'print("Hello from a sandbox")'] }, { timeoutMs: 60_000 });
console.log({ exitCode: result.exitCode, stdout: result.stdout, stderr: result.stderr, incomplete: result.incomplete, process: result.process.name });
```

```text
> GET https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab
>   authorization: Bearer labtoken
< 200 {"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","core":{"status":"running","createdAt":"2026-09-29T08:00:00Z","etag":"\"2\"","imageRef":"python:3.12","resources…
> POST https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab/endpoint-credentials
>   authorization: Bearer labtoken
>   content-type: application/json
>   {"permissions":["sandboxesExec"]}
< 200 {"token":"endpoint-labtoken","expireTime":"2026-09-29T15:26:48.519Z","permissions":["sandboxesExec"],"sandbox":"sandboxes/sbx_01lab","audience":"sbx-01lab.sandb…
> POST https://sbx-01lab.sandboxes.example/api/v1/processes
>   authorization: Bearer endpoint-labtoken
>   content-type: application/json
>   idempotency-key: 852687da-7106-4586-82ff-dc72df75049a
>   {"cmd":["python","-c","print(\"Hello from a sandbox\")"]}
< 201 {"name":"processes/p_01lab","uid":"p_01lab","pid":42,"state":"running","lastStreamSequence":"0","receiptKind":"fresh","label":"p_01lab"}
> GET https://sbx-01lab.sandboxes.example/api/v1/processes/p_01lab/output?resumeFrom=0&maxBytes=1048576
>   authorization: Bearer endpoint-labtoken
< 200 {"chunks":[],"nextResumeFrom":"0"}
> GET https://sbx-01lab.sandboxes.example/api/v1/processes/p_01lab/output?resumeFrom=0&maxBytes=1048576
>   authorization: Bearer endpoint-labtoken
< 200 {"chunks":[{"stream":"stdout","data":"SGVsbG8gZnJvbSBhIHNhbmRib3gK","streamSequence":"1"}],"nextResumeFrom":"1"}
> GET https://sbx-01lab.sandboxes.example/api/v1/processes/p_01lab/output?resumeFrom=1&maxBytes=1048576
>   authorization: Bearer endpoint-labtoken
< 200 {"chunks":[{"stream":"stderr","data":"YSB3YXJuaW5nCg==","streamSequence":"2"}],"nextResumeFrom":"2","exited":{"exitCode":3}}
{
  exitCode: 3,
  stdout: 'Hello from a sandbox\n',
  stderr: 'a warning\n',
  incomplete: false,
  process: 'processes/p_01lab'
}
```

Read it request by request:

1. **`GET …/v1/sandboxes/sbx_01lab`** goes to the management API with your account's token, `labtoken` here. The reply carries `core.endpoint`, with the sandbox's own address and the operations it supports.
2. **`POST …/endpoint-credentials`** asks the management API for a token for that one sandbox. The body names the permission it needs, `sandboxesExec`. The stand-in's reply has a `token`, an `expireTime` ten minutes after the request, and an `audience`, the sandbox's host. The SDK checks this reply before it uses the token. This is `validateCredential` in `dist/sandboxes-client.js` (from the source):

   ```js
   if (raw.sandbox !== endpoint.sandbox || raw.audience !== endpoint.credentialAudience || !Array.isArray(raw.permissions) || raw.permissions.length !== requested.length || …)
       throw new SandboxesError('Endpoint credential scope differs from the request');
   const expires = typeof raw.expireTime === 'string' ? Date.parse(raw.expireTime) : NaN;
   if (!Number.isFinite(expires) || expires <= Date.now())
       throw credentialExpired();
   const renewAt = expires - Math.min(sdkDefaults.TokenRefreshSkewSeconds * 1000, (expires - Date.now()) / 10);
   ```

   - `sandbox` and `audience` must be the ones the endpoint advertised, and `permissions` must be exactly the ones asked for, no more and no fewer. Otherwise the SDK throws `Endpoint credential scope differs from the request`.
   - An `expireTime` that doesn't parse, or has passed, throws a `RequestError` with code `unauthenticated` and reason `ENDPOINT_CREDENTIAL_EXPIRED`. That's why the stand-in computes `expireTime` from the clock: a fixed time works until the day it passes.
   - `renewAt` is when the SDK asks for a new token. `TokenRefreshSkewSeconds` is `30` in the SDK's defaults, so a ten-minute token is renewed 30 seconds before it expires. A token with less than five minutes left is renewed when a tenth of its remaining time is left. The SDK "obtains a token scoped to that sandbox and the operation, then reuses or renews the token as needed" (from the docs).
3. **`POST https://sbx-01lab…/api/v1/processes`** goes to the sandbox itself, with the sandbox token, not your account token. The body is `cmd`, the argument vector. The SDK added an `Idempotency-Key` it generated. The reply is `201` with a process: its `name`, `pid`, `state` and `receiptKind: fresh`, which means this request started it.
4. **`GET …/output?resumeFrom=0&maxBytes=1048576`** reads output. `resumeFrom` is a position in the process's output, and `maxBytes` is 1 MiB. The first read got nothing yet, so `nextResumeFrom` stayed `0`.
5. The next reads got chunks. `data` is base64: `SGVsbG8gZnJvbSBhIHNhbmRib3gK` is `Hello from a sandbox\n`. Each chunk has a `stream` (`stdout`, `stderr`, or `pty` for a terminal) and a `streamSequence`.
6. The last read has `exited: {"exitCode": 3}`, so the SDK stopped reading and returned the result.

The result shows two things. First, the call succeeded even though the command failed with exit code 3: "A successful SDK call does not mean the command succeeded: inspect its exit code" (from the docs). Second, stderr is kept apart from stdout.

The `sandboxesExec` token was scoped to one sandbox and one kind of operation. The docs name the permissions: "creating a sandbox requires `sandboxesCreate`, reading it requires `sandboxesRead`, and deleting it requires `sandboxesDelete`", and "running a command requires `sandboxesExec` and obtaining its token requires `sandboxesCredential`" (from the docs). File writes and reads ask for `sandboxesFilesWrite` and `sandboxesFilesRead`, as you'll see.

"Don't send the Docker Hub token used for management requests to a sandbox endpoint" (from the docs). The SDK never does. If you call the REST API yourself, get an endpoint credential first.

### Capabilities

The endpoint lists what it can do, and the SDK checks that list before it sends anything. Here's a sandbox whose endpoint doesn't advertise `listProcesses`, asked to list processes:

```js
console.log('capabilities:', sandbox.core.endpoint.capabilities.join(' '));
try { await sandbox.processes.all({ filter: 'label=build,state=running' }).collect(); } catch (e) { console.log(e.constructor.name + ':', e.message); }
```

```text
capabilities: createProcess exec getProcess readOutput list mkdir stat remove
Error: The endpoint does not support this operation
```

No request was sent. The error is a plain `Error`, not an API error, because the server never saw it. Once the endpoint advertises `listProcesses`, the same call gets a credential and lists them. You'll see that output in the processes section.

"A sandbox's endpoint can change when its runtime changes. Read the sandbox resource again before reconnecting to get its endpoint" (from the docs). `sandbox.refresh()` does that.

## Signing in

The client needs one credential source. The SDK has four helpers, and `SandboxesOptions` takes two more shapes:

| Option | Use it for | What happens |
| --- | --- | --- |
| `auth: oauth({ onVerification })` | A person at a terminal or browser | Device sign-in: the SDK shows a URL and code, waits, then keeps and refreshes the tokens in memory. |
| `auth: pat({ username, personalAccessToken })` | CI and unattended programs | The SDK exchanges the PAT for a short-lived access token, and exchanges it again before it expires. |
| `auth: bearer(accessToken)` | An access token you already have | Sent as is. When it expires, make a new client. |
| `auth: { getAccessToken }` | Your own credential system | The SDK calls your function for a token. You keep it fresh. |
| `accessToken: '…'` | A fixed bearer token | Same as `bearer()`. The lab uses this. |
| `tokenProvider: () => …` | A token read on each request | Same idea as `getAccessToken`. |

"Use one credential source per client. The SDK does not read environment variables or credentials saved by Docker command-line tools automatically" (from the docs). SDK sign-in is also "separate from `docker login` and `sbx login`" (from the docs).

### Browser sign-in

```typescript
import { oauth, Sandboxes } from '@docker/sandboxes';

const auth = oauth({
  onVerification({ verificationUriComplete, verificationUri, userCode }) {
    console.log(`Open ${verificationUriComplete ?? verificationUri}`);
    console.log(`Verification code: ${userCode}`);
  },
});
await auth.getAccessToken();
const client = new Sandboxes({ auth });
```

(from the docs)

- **`auth.getAccessToken()`** waits until the person finishes. Call it before the first API request: "Attended sign-in follows the device code's lifetime, not the 30-second request timeout" (from the README), but API requests have their own deadlines.
- Browser sign-in "supports single sign-on and two-factor authentication" (from the docs).
- If the person denies it or the code expires, it throws. Run again for a new code.
- Tokens live in memory, so each run signs in again. To keep them between runs, pass a store: `store: fileOAuthCredentialStore({path: '.docker-sandboxes/oauth.json'})`. That file "stores plaintext credentials with restrictive POSIX permissions" (from the README). It works in Node.js on macOS and Linux, "but not in browsers or on Windows" (from the docs). For a keychain or secret manager, implement `OAuthCredentialStore` with `load` and `save`.
- You can share one authenticator between clients. "Closing one client leaves the authenticator usable by the others" (from the docs).

### A personal access token

For automation, create a PAT with the `sandbox:use` permission. "Registry permissions alone don't grant Cloud Sandboxes access" (from the docs).

```typescript
import { pat, Sandboxes } from '@docker/sandboxes';

const username = process.env.DOCKER_ID;
const personalAccessToken = process.env.DOCKER_PAT;
if (!username || !personalAccessToken) {
  throw new Error('Set DOCKER_ID and DOCKER_PAT');
}

const client = new Sandboxes({
  auth: pat({ username, personalAccessToken }),
});
```

(from the docs)

Here's what the SDK does with it. This ran against the printing stand-in with the made-up username `lab-user` and PAT `dckr_pat_labonly`, and the stand-in answered the exchange with a made-up token:

```js
const auth = pat({ username: 'lab-user', personalAccessToken: 'dckr_pat_labonly', fetch, transportRetries: 'none' });
const client = new Sandboxes({ auth, fetch, transportRetries: 'none' });
console.log('page 1:', JSON.stringify(await client.list()));
console.log('page 1 again:', JSON.stringify(await client.list()));
```

```text
> POST https://hub.docker.com/v2/auth/token
>   content-type: application/json
>   {"identifier":"lab-user","secret":"dckr_pat_labonly"}
< 200 {"access_token":"eyJhbGciOiJub25lIiwidHlwIjoiSldUIn0.eyJzdWIiOiJsYWItdXNlciIsImV4cCI6MTc5MDY2NzUyOH0.labsig"}
> GET https://connect.docker.com/sandboxes/v1/sandboxes
>   authorization: Bearer eyJhbGciOiJub25lIiwidHlwIjoiSldUIn0.eyJzdWIiOiJsYWItdXNlciIsImV4cCI6MTc5MDY2NzUyOH0.labsig
< 200 {"sandboxes":[],"nextPageToken":""}
page 1: {"items":[],"nextPageToken":""}
> GET https://connect.docker.com/sandboxes/v1/sandboxes
>   authorization: Bearer eyJhbGciOiJub25lIiwidHlwIjoiSldUIn0.eyJzdWIiOiJsYWItdXNlciIsImV4cCI6MTc5MDY2NzUyOH0.labsig
< 200 {"sandboxes":[],"nextPageToken":""}
page 1 again: {"items":[],"nextPageToken":""}
```

- The first API call triggered the exchange: `POST https://hub.docker.com/v2/auth/token` with `identifier` and `secret`.
- The reply's `access_token` is a JWT. The SDK reads only its `exp` claim, to know when to renew: "The API validates the token; the SDK reads its expiry only to schedule renewal" (from the README).
- The second call reused the token. No second exchange.
- The PAT itself never went to `connect.docker.com`. "The Sandboxes API accepts the access token returned by the exchange, not the PAT itself" (from the docs).

A rejected PAT fails before any API request:

```text
> POST https://hub.docker.com/v2/auth/token
>   content-type: application/json
>   {"identifier":"lab-user","secret":"dckr_pat_wrong"}
< 401 {"detail":"incorrect username or password"}
AuthenticationError | unauthenticated: Docker rejected the personal access token | 401 unauthenticated
```

That's `e.constructor.name`, `e.message`, `e.httpStatus` and `e.code`. The 401 reply body is the stand-in's. The error class and message are the SDK's.

Keep the PAT on the machine that runs your program: "Do not put it in a sandbox's environment, source code, or logs" (from the docs).

### Calling the REST API with curl

Without the SDK, you do the exchange yourself:

```console runnable
$ ACCESS_TOKEN=$(curl --silent --show-error --fail --request POST \
  --url https://hub.docker.com/v2/auth/token \
  --header "Content-Type: application/json" \
  --data '{"identifier":"<DOCKER_ID>","secret":"<PERSONAL_ACCESS_TOKEN>"}' \
  | jq -er '.access_token')
```

(from the docs)

Then send `Authorization: Bearer <access_token>` to `https://connect.docker.com/sandboxes`, and append `/v1` routes to it: `/v1/sandboxes` becomes `https://connect.docker.com/sandboxes/v1/sandboxes`. You also renew the token yourself.

If you manage tokens but still want the SDK for requests, use `auth: bearer(accessToken)`, or `auth: { getAccessToken: tokenProvider }` so the SDK asks your code each time. "Do not return an expired token" (from the docs).

### Environment variables that move the SDK

The SDK reads four environment variables that change where it sends credentials:

| Variable | Overrides | Default |
| --- | --- | --- |
| `SANDBOXES_API_URL` | Management API base, without `/v1` | `https://connect.docker.com/sandboxes` |
| `DOCKER_OAUTH_ISSUER` | OAuth issuer and its device and token endpoints | `https://login.docker.com/` |
| `DOCKER_TOKEN_EXCHANGE_URL` | PAT exchange endpoint | `https://hub.docker.com/v2/auth/token` |
| `DOCKER_GOVERNANCE_URL` | Personal Governance RPC base | `https://hub.docker.com/rpc` |

(from the README)

They exist for Docker's own integration testing. "Unless you intentionally use internal integration overrides, unset `SANDBOXES_API_URL`, `DOCKER_OAUTH_ISSUER`, `DOCKER_TOKEN_EXCHANGE_URL`, and `DOCKER_GOVERNANCE_URL` before creating clients or authenticators" (from the README). An inherited `DOCKER_TOKEN_EXCHANGE_URL` would send your PAT somewhere else.

### Proxies and custom CAs

The `fetch` option on a client covers API requests only. Sign-in has its own: pass `fetch` and `transportRetries: 'none'` to `pat()` or `oauth()` as well. "A client's `fetch` option controls API requests only; it does not reconfigure a shared authenticator" (from the README). The PAT example above did exactly that, which is how the exchange reached the stand-in.

```quiz
id: api-two-tokens
question: "Your program calls `sandbox.processes.run(...)`. Which token does the request to `https://<sandbox host>/api/v1/processes` carry?"
options:
  - text: "A token for that one sandbox, which the SDK got from `POST …/endpoint-credentials` with the `sandboxesExec` permission"
    correct: true
  - text: "Your Docker access token, the same one the management API gets"
    why: "\"Don't send the Docker Hub token used for management requests to a sandbox endpoint\" (from the docs). The capture shows `Bearer endpoint-labtoken` there."
  - text: "Your PAT"
    why: "A PAT only goes to the exchange at `hub.docker.com/v2/auth/token`. No Sandboxes endpoint accepts it."
  - text: "No token; the endpoint URL is secret"
    why: "Every sandbox endpoint request is authenticated, with a short-lived bearer token scoped to that sandbox."
explain: "Management requests go to `connect.docker.com/sandboxes` with your account's access token. Process and file requests go to `core.endpoint.uri` with a short-lived token scoped to that sandbox and operation, which the SDK obtains and renews for you."
```

## Kits and images

A sandbox starts from one of four sources:

| Source | What it provides | How to create a sandbox |
| --- | --- | --- |
| Bundled kit | An image reference and configuration included in the SDK's catalog | `client.kits.launch('shell')` |
| Custom kit | An environment defined by a kit you obtain separately | `client.create()` with prepared kit artifacts |
| Registry image (`imageRef`) | A container image to use with your own sandbox settings | `client.create({ imageRef: 'ubuntu:24.04', resources: 'small' })` |
| Image resource (`image`) | An image already prepared for Cloud Sandboxes, including its compute settings | `client.create({ image: 'images/<uid>' })` |

(from the docs)

### The bundled kits

The kits are inside the npm package. `client.kits.list()` reads them locally, without a request:

```js
for (const kit of client.kits.list()) console.log(kit.name.padEnd(13), (kit.vendor || '-').padEnd(10), kit.imageRef);
```

```text
claude        Anthropic  docker/sandbox-templates:claude-code-docker
codex         OpenAI     docker/sandbox-templates:codex-docker
cursor        Cursor     docker/sandbox-templates:cursor-agent-docker
devin         Cognition  docker/sandbox-templates:devin-docker
docker-agent  Docker     docker/sandbox-templates:docker-agent-docker
gemini        Google     docker/sandbox-templates:gemini-docker
opencode      OpenCode   docker/sandbox-templates:opencode-docker
shell         -          docker/sandbox-templates:shell-docker
```

Each entry also has `displayName`, `source` (the kit's `spec.yaml` in the `docker/sandboxes` repository at the commit the SDK was built from) and `digest`. "Bundled kits are tied to the SDK release" (from the docs): upgrading the SDK can change this list.

`shell` needs no model provider. The agent kits do: "To run an AI agent, provide credentials for its model provider, such as an Anthropic API key for Claude Code" (from the docs). The secrets section shows how.

### What a kit launch sends

A launch doesn't send the kit's name alone. It sends the whole kit definition, serialized, in the create request. This program launches `shell` against a `fetch` that keeps the request, then decodes what the SDK put in it:

```js
await client.kits.launch('shell');
const bytes = Buffer.from(sent.kits[0].artifact.inline, 'base64');
const artifact = JSON.parse(bytes.toString());
console.log('ref:', JSON.stringify(sent.kits[0].artifact.ref), '|', bytes.length, 'bytes of JSON');
console.log('fields:', Object.keys(artifact).join(', '));
console.log('manifest:', JSON.stringify(artifact.manifest));
console.log('credential services:', artifact.credentials.map((c) => c.service).join(' '));
console.log('github:', JSON.stringify(artifact.credentials.find((c) => c.service === 'github')));
console.log('commands:', JSON.stringify(artifact.commands));
```

```text
ref: {"ref":"shell","kind":"sandbox"} | 2465 bytes of JSON
fields: manifest, credentials, environment, commands
manifest: {"schemaVersion":"2","kind":"sandbox","name":"shell","template":"docker/sandbox-templates:shell-docker","runOptions":["-l"],"interactiveOptions":["-l"]}
credential services: anthropic github google mistral nebius openai openrouter xai
github: {"service":"github","apiKey":{"name":"GH_TOKEN","inject":[{"domain":"api.github.com","header":"Authorization","format":"Bearer %s"},{"domain":"copilot.github.com","header":"Authorization","format":"Bearer %s"},{"domain":"github.com","header":"Authorization","format":"Bearer %s"},{"domain":"raw.githubusercontent.com","header":"Authorization","format":"Bearer %s"}]}}
commands: {"startup":[{"command":["sh","-c","{ command -v apt-get && apt-get update -qq -y || true; } >/dev/null 2>&1 </dev/null &"],"user":"root","description":"Update apt package cache in background"}]}
```

- **`ref`** names the kit's source, `shell`, of `kind: sandbox`. "The `ref` identifies the kit's source. It doesn't trigger a registry pull" (from the docs).
- **`inline`** is the artifact itself, base64 in JSON: 2,465 bytes here. It's the v2 kit format from the kits lessons, resolved.
- **`manifest`** has `schemaVersion: "2"`, `kind: sandbox`, the `template` image, and `-l` so the shell starts as a login shell.
- **`credentials`** lists the services this kit can use a secret for. For `github`, a stored secret's value becomes `GH_TOKEN`, and the proxy puts it in the `Authorization` header as `Bearer %s` for those four domains.
- **`commands.startup`** runs `apt-get update` in the background as root, so the package list is fresh by the time you need it.

That startup command matters: `launchAndWait()` returns when the sandbox is `running`, and "Kit setup commands, such as installing tools or cloning a repository, can still be running at that point" (from the docs). The SDK has no helper that waits for kit setup. If your job depends on it, check for its result yourself, "for example, a completion marker written after a repository clone finishes, or a successful health check from a service", and "Poll with a delay between checks and a timeout so your application stops waiting if setup fails" (from the docs).

### What `launch` refuses

The helpers take bundled names only, and a kit brings its own image. Both mistakes are caught before any request:

```js
for (const [name, input] of [['python', {}], ['shell', { imageRef: 'python:3.12' }]]) {
  try { await client.kits.launch(name, input); } catch (e) { console.log(`launch(${JSON.stringify(name)}, ${JSON.stringify(input)}) ->`, e.constructor.name + ':', e.message); }
}
```

```text
launch("python", {}) -> TypeError: Unknown bundled kit
launch("shell", {"imageRef":"python:3.12"}) -> TypeError: A named kit supplies its image and agent
```

### Kits from elsewhere

For any other kit, like the community ones in `docker/sbx-kits-contrib` or `docker.io/sbx/hermes-agent-kit:latest`, your code has to build the artifact: "you need code outside the SDK that loads the kit definition and its supporting files into the serialized v2 artifact format accepted by the API" (from the docs). Then pass it to `client.create()`:

```typescript
function createFromKit(reference: string, artifactBytes: Uint8Array) {
  return client.create({
    resources: 'small',
    kits: [
      {
        artifact: {
          ref: { ref: reference, kind: 'sandbox' },
          inline: artifactBytes,
        },
      },
    ],
  });
}
```

(from the docs)

"Raw `spec.yaml`, ZIP files, and OCI manifests aren't valid inputs for this field" (from the docs). The `kits` array holds one sandbox kit plus any mixins. To run a public kit by reference without writing that code, use the Agentic Platform Console.

### Registry images

`imageRef` is any image the service can pull: "Use a versioned reference or digest when repeatability matters. The image must include `/bin/sh`" (from the docs). Give it a size, since there's no kit to supply one. Inside, "Read `WORKSPACE_DIR` to find the workspace rather than assuming a path" (from the docs).

### Image resources

An image resource is an image Docker has prepared and stored for you, named `images/<uid>`. Registering one is three steps:

1. **`client.images.create({ displayName, fromImage: { resources }, startCmd }, { idempotencyKey })`** creates the record and returns a push target: a registry reference and a temporary credential. "Save the target from the initial response: later image reads do not issue a replacement upload credential" (from the docs).
2. **Push the image** to that target with any OCI client, before the credential expires.
3. **Read it with `client.images.get(name)`** until its status is `completed`.

The statuses, from the spec: `pending` (a build hasn't started), `waitingForPush` (content hasn't arrived), `preparing`, `completed` (ready), `failed` and `deleted`. By default, an account can prepare 3 images at once.

Then `client.create({ image: 'images/<uid>' })`. "When you use `image`, omit `resources` because the image resource supplies its compute settings" (from the docs). `client.images.all({ filter: 'status=completed' })` lists the ready ones, `image.getPullSpec()` gives the references and digest to pull it elsewhere, and `image.delete()` removes it.

## The create request

`kits.launch()` and `client.create()` both end in `POST /v1/sandboxes`. The SDK's options are friendlier than the API's fields, so it's worth seeing one mapped. This launch uses almost every option:

```js
const created = await client.kits.launch('shell', {
  displayName: 'lab-shell',
  environment: { PROJECT: 'lab' },
  lifecycle: { timeoutMs: 2 * 60 * 60 * 1000, onTimeout: 'stop', autoResume: true },
  storage: { secrets: ['secrets/sec_01lab'], volumes: [{ volume: 'volumes/vol_01lab', target: '/workspace/data' }] },
  network: { policyIds: ['pol_01lab'] },
}, { idempotencyKey: 'job-42-create-sandbox' });
console.log('returned:', created.constructor.name, created.name, created.status);
```

```text
> POST https://connect.docker.com/sandboxes/v1/sandboxes
>   authorization: Bearer labtoken
>   content-type: application/json
>   idempotency-key: job-42-create-sandbox
>   {
>     "displayName": "lab-shell",
>     "environment": {
>       "PROJECT": "lab"
>     },
>     "features": {
>       "managedVolumes": {
>         "attachments": [
>           {
>             "volume": "volumes/vol_01lab",
>             "target": "/workspace/data"
>           }
>         ]
>       },
>       "storedSecrets": {
>         "secrets": [
>           "secrets/sec_01lab"
>         ]
>       },
>       "timeouts": {
>         "timeout": "7200s",
>         "onTimeout": "stop",
>         "autoResume": true
>       }
>     },
>     "kits": [
>       {
>         "artifact": {
>           "ref": {
>             "ref": "shell",
>             "kind": "sandbox"
>           },
>           "inline": "<3288 characters of base64>"
>         }
>       }
>     ],
>     "policyIds": [
>       "pol_01lab"
>     ],
>     "resources": {
>       "cpus": 2,
>       "memoryMib": "4096"
>     }
>   }
< 202 {"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","core":{"status":"creating","createdAt":"2026-09-29T08:00:00Z","etag":"\"1\"","imageRef":"docker/sandbox-templat…
returned: Sandbox sandboxes/sbx_01lab creating
```

The body was printed in full, except the artifact, shortened to its length. Option by option:

| SDK option | Request field |
| --- | --- |
| `displayName` | `displayName` |
| `environment` | `environment`, as is |
| `lifecycle.timeoutMs: 7200000` | `features.timeouts.timeout: "7200s"` |
| `lifecycle.onTimeout`, `lifecycle.autoResume` | `features.timeouts.onTimeout`, `features.timeouts.autoResume` |
| `storage.secrets` | `features.storedSecrets.secrets` |
| `storage.volumes` | `features.managedVolumes.attachments`, each `{volume, target}` |
| `network.policyIds` | `policyIds`, at the top level |
| the kit name | `kits[0].artifact` with `ref` and `inline` |
| no `resources` | `resources: {cpus: 2, memoryMib: "4096"}`, the `small` default |
| second argument `idempotencyKey` | the `Idempotency-Key` header |

Things to notice:

- **Durations are strings in seconds.** The SDK takes milliseconds; the API takes `"7200s"`.
- **64-bit integers are strings.** `memoryMib` is `"4096"`, not `4096`. The spec sends every 64-bit integer as a JSON string, so no JavaScript number rounds it.
- **The reply is 202** with the sandbox in `creating`. `launch()` returns a `Sandbox` handle right away; it doesn't wait.
- **`environment` is not for secrets.** The spec calls it non-secret. Keys go in the secret store.

### Names and display names

A resource's `name`, like `sandboxes/sbx_01lab`, is assigned by the server and "stays the same throughout the resource's lifetime" (from the docs). Pass the whole name, prefix included. `displayName` is a label you choose. The spec limits it to 64 characters matching `^[a-zA-Z0-9_-]*$`, and `displayNamePrefix` is an alternative that lets the server finish the name. You can't send both. A space is refused:

```js
try { await client.create({ imageRef: 'python:3.12', displayName: 'python worker' }); } catch (e) {
  console.log(e.constructor.name, e instanceof SandboxesError, e.code, e.httpStatus, e.outcome);
  console.log('decoded:', JSON.stringify(e.decoded));
}
```

```text
> POST https://connect.docker.com/sandboxes/v1/sandboxes
>   authorization: Bearer labtoken
>   content-type: application/json
>   idempotency-key: b855dbf0-ebc8-4c71-8d57-2723c9729eb4
>   {"displayName":"python worker","imageRef":"python:3.12"}
< 400 {"code":"invalidArgument","message":"validation error","details":[{"@type":"type.googleapis.com/buf.validate.Violations","violations":[{"field":{"elements":[{"f…
ValidationError true invalidArgument 400 rejected
decoded: {"raw":{"code":"invalidArgument","message":"validation error","details":[{"@type":"type.googleapis.com/buf.validate.Violations","violations":[{"field":{"elements":[{"fieldNumber":2,"fieldName":"display_name","fieldType":"TYPE_STRING"}]},"ruleId":"string.pattern","message":"value does not match regex pattern `^[a-zA-Z0-9_-]*$`"}]}]},"httpStatus":400,…}
```

The 400 body is the stand-in's, shaped like a real validation error: a `buf.validate.Violations` detail naming the field, `display_name`, and the rule, `string.pattern`. The SDK turned it into a `ValidationError`, a subclass of `SandboxesError`, with `code`, `httpStatus` and `outcome: rejected`. `e.decoded` has the details parsed by type. Handle errors by `code` and detail types, never by message text.

### Sizes

A size is a CPU and memory pair. Only these pairs exist:

| SDK size name | CPUs | Memory | Memory in MiB |
| --- | ---: | ---: | ---: |
| `micro` | 1 | 2 GiB | 2048 |
| `small` | 2 | 4 GiB | 4096 |
| `medium` | 4 | 8 GiB | 8192 |
| `large` | 8 | 16 GiB | 16384 |
| `xl` | 16 | 32 GiB | 32768 |

(from the docs)

```js
for (const resources of ['medium', { cpus: 2, memoryMib: 4096 }, 'huge']) {
  try {
    const sized = await client.create({ imageRef: 'python:3.12', displayName: 'sized', resources });
    console.log(JSON.stringify(resources), '->', JSON.stringify(sized.core.resources));
  } catch (e) { console.log(JSON.stringify(resources), '->', e.constructor.name + ':', e.message); }
}
```

```text
> POST https://connect.docker.com/sandboxes/v1/sandboxes
…
>   {
>     "displayName": "sized",
>     "imageRef": "python:3.12",
>     "resources": {
>       "cpus": 4,
>       "memoryMib": "8192"
>     }
>   }
…
"medium" -> {"cpus":4,"memoryMib":"8192"}
…
>     "resources": {
>       "cpus": 2,
>       "memoryMib": 4096
>     }
…
{"cpus":2,"memoryMib":4096} -> {"cpus":2,"memoryMib":4096}
"huge" -> TypeError: Unknown compute size
```

- A name becomes the pair, with `memoryMib` as a string.
- An explicit object is sent exactly as you wrote it, number and all.
- An unknown name never leaves your machine.

"Named sizes are an SDK convenience. In direct REST requests, supply both `resources.cpus` and `resources.memoryMib`" (from the docs). A pair that isn't in the table, like 1 CPU with 1024 MiB, is refused by the service.

### The rest of the request

The spec's `CreateSandboxRequest` has more fields than the SDK helpers put in front of you:

- **`agent`**: the agent to run, set by a kit.
- **`image`** or **`imageRef`**: exactly one of them.
- **`pullPolicy`**: `unspecified` or `always`. It "retains shared image-pull semantics and explicit support errors" (from the spec), so a backend that can't honor `always` refuses it.
- **`platform`**: the OCI platform, an `os` such as `linux` and an `architecture` such as `amd64` or `arm64`.
- **`startupExecution`**: how the image's own startup command runs. It "persists for the sandbox lifetime" (from the spec).
- **`labels`**: up to 64 key-value pairs, fixed at creation.
- **`mcp`**: MCP servers and a gateway, covered below.
- **`networkPolicies`**: inline rules, next to `policyIds` that refer to stored policies.

## States and waiting

A sandbox is always in one of these states:

| Status | Meaning (from the spec) |
| --- | --- |
| `creating` | provisioning has not completed |
| `starting` | a stopped sandbox is starting or resuming |
| `running` | the sandbox is running |
| `stopping` | the sandbox is stopping or hibernating |
| `stopped` | the sandbox is not running and may be started |
| `failed` | the sandbox reached an unrecoverable failure |
| `deleting` | deletion is accepted; reads continue until removal |
| `degraded` | runtime contact is lost; recovery or failure may follow |

An action that takes time answers **202**: "HTTP 202 means the action was accepted and is still in progress. Read the resource repeatedly until it reaches the state you need" (from the docs). The SDK's waiters do the reading: `waitUntilRunning()`, `waitUntilStopped()`, `waitUntilDeleted()`, and `waitUntilReady()` for snapshots.

- They poll every 250 ms unless you pass `pollIntervalMs`.
- "Waiters default to five minutes. Pass `{ timeoutMs: 60_000 }` to change the deadline. A timeout leaves the sandbox in place" (from the README).
- A failure throws a `WaitError`, which keeps "the last observed resource in `WaitError.resource`" (from the README). A failed sandbox's `failure` field says why.
- If a wait times out, "the action can still finish. Inspect the resource before trying again or deleting it" (from the docs).

### Stop and start

Every action returns a new handle. The old one doesn't change:

```js
const stopping = await sandbox.stop();
console.log('stop returned:', stopping.status, stopping.etag, '| the old handle still says:', sandbox.status, sandbox.etag);
const stopped = await stopping.waitUntilStopped({ pollIntervalMs: 10 });
console.log('stopped:', stopped.status, stopped.etag);
const running = await (await stopped.start()).waitUntilRunning({ pollIntervalMs: 10 });
console.log('running:', running.status, running.etag);
```

```text
> POST https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab/stop
>   authorization: Bearer labtoken
>   content-type: application/json
>   idempotency-key: 594a949e-df47-4d7c-8a30-db9de0636cb3
>   if-match: "1"
>   {}
< 202 {"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","displayName":"lab-shell","core":{"status":"stopping","createdAt":"2026-09-29T08:00:00Z","etag":"\"2\"","imageRe…
stop returned: stopping "2" | the old handle still says: running "1"
> GET https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab
>   authorization: Bearer labtoken
< 200 {"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","displayName":"lab-shell","core":{"status":"stopped","createdAt":"2026-09-29T08:00:00Z","etag":"\"3\"","imageRef…
stopped: stopped "3"
> POST https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab/start
>   authorization: Bearer labtoken
>   content-type: application/json
>   idempotency-key: fc0924e4-833d-4203-b114-c51dc53b7f0c
>   if-match: "3"
>   {}
< 202 {"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","displayName":"lab-shell","core":{"status":"starting","createdAt":"2026-09-29T08:00:00Z","etag":"\"4\"","imageRe…
> GET https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab
>   authorization: Bearer labtoken
< 200 {"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","displayName":"lab-shell","core":{"status":"running","createdAt":"2026-09-29T08:00:00Z","etag":"\"5\"","imageRef…
running: running "5"
```

- **`POST …/stop`** sent `If-Match: "1"`, the etag of the handle it was called on, and an idempotency key the SDK made up. The body is empty, `{}`.
- **The reply was 202** with `stopping` and etag `"2"`. `stop()` returned that as a new handle. `sandbox` still says `running "1"`.
- **`waitUntilStopped()`** read the sandbox until it was `stopped`, now at `"3"`, and returned another new handle.
- **`start()`** on that handle sent `If-Match: "3"`, and the wait ended at `running "5"`.

The stand-in settles in one read. A real sandbox takes seconds, and the waiter reads it many times.

What a stop keeps is recorded per sandbox, as a `StopMemoryOutcome` (from the spec): `discard` "retains disk and starts a fresh process tree", and `preserve` "restores the stopped process tree on start". Either way the disk stays. "Do not assume that a process connection from before the stop remains usable" (from the docs).

### Delete

Deleting has the most outcomes. This deletes a running sandbox with `force`, waits, then deletes it again:

```js
const deleting = await fresh.delete({ force: true }, { idempotencyKey: 'job-42-delete' });
console.log('delete returned:', deleting?.status);
try { await deleting?.waitUntilDeleted({ pollIntervalMs: 10 }); console.log('waitUntilDeleted resolved'); } catch (e) {
  console.log(e.constructor.name, '| kind:', e.kind, '| cause:', e.cause?.constructor.name, e.cause?.code, '| last status seen:', e.resource?.core?.status);
}
console.log('delete returned:', await fresh.delete({ force: true }));
```

```text
> DELETE https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab?force=true
>   authorization: Bearer labtoken
>   idempotency-key: job-42-delete
>   if-match: "5"
< 202 {"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","displayName":"lab-shell","core":{"status":"deleting","createdAt":"2026-09-29T08:00:00Z","etag":"\"6\"","imageRe…
delete returned: deleting
> GET https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab
>   authorization: Bearer labtoken
< 404 {"code":"notFound","message":"sandbox not found"}
ResourceWaitError | kind: request | cause: NotFoundError notFound | last status seen: deleting
> DELETE https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab?force=true
>   authorization: Bearer labtoken
>   idempotency-key: 91d36ffa-8f39-4d55-9aa8-60db2e604d70
>   if-match: "5"
< 204
delete returned: undefined
```

- **`force: true`** became `?force=true`. It "requests deletion even when the backend would otherwise refuse the state" (from the spec), but "It does not guarantee that every state can be deleted immediately; handle a refusal rather than assuming cleanup succeeded" (from the docs).
- **202 with `deleting`**: accepted, not finished. The API returns "HTTP 202 while the sandbox is being deleted and HTTP 204 when deletion is complete" (from the docs).
- **The wait failed on a 404.** The stand-in removed the sandbox between reads and answered `notFound`. The SDK didn't call that success: it threw `ResourceWaitError` with the `NotFoundError` as its cause and `deleting` as the last state it saw. That's deliberate: "HTTP 204 confirms deletion; otherwise, wait on the returned resource. An unexplained 404 does not confirm deletion" (from the README). A 404 can also mean a wrong name, a missing permission, or a route the service doesn't serve.
- **The second delete got 204**, and `delete()` returned `undefined`. "Repeating a completed deletion is safe" (from the docs), and a 204 is the confirmation. That's why the docs' program writes `deleting?.waitUntilDeleted()`.

If you stop before deleting, wait for the stop to finish: "deletion during a stop or resume can be refused" (from the docs). And "Deletion removes its processes and sandbox-local files, so download results or save a snapshot first" (from the docs). Volumes, snapshots and secrets have their own lifetimes and aren't deleted with it.

## Etags and handles

Every resource has an `etag`, a version. Changes send it back in `If-Match`, so you never change a sandbox someone else changed since you read it. The SDK "sends the etag stored in the resource object you're using" (from the docs). Using an old handle after a change shows what happens:

```js
try { await sandbox.stop(); } catch (e) { console.log(e.constructor.name, e instanceof RequestError, e.httpStatus, e.code); }
const fresh = await sandbox.refresh();
console.log('refreshed:', fresh.etag, '| original handle:', sandbox.etag);
```

```text
> POST https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab/stop
>   authorization: Bearer labtoken
>   content-type: application/json
>   idempotency-key: c5c7e420-d62a-4a5d-ace3-f9daa92143ad
>   if-match: "1"
>   {}
< 412 {"code":"failedPrecondition","message":"etag mismatch"}
PreconditionError true 412 failedPrecondition
> GET https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab
>   authorization: Bearer labtoken
< 200 {"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","displayName":"lab-shell","core":{"status":"running","createdAt":"2026-09-29T08:00:00Z","etag":"\"5\"","imageRef…
refreshed: "5" | original handle: "1"
```

- `sandbox` was the handle from before the stop and start, still at `"1"`. The sandbox was at `"5"`, so the stop got **412**, and the SDK threw a `PreconditionError`.
- **`refresh()`** read it and returned a new handle at `"5"`. The original stays at `"1"`: "Refreshing does not change the original handle, so call delete on the returned one" (from the docs).

The real API says which version is current, in a typed detail. This stand-in reply is shaped like the spec's:

```text
> DELETE https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab?force=true
>   authorization: Bearer labtoken
>   idempotency-key: bfe093d1-acf1-4b0d-a41a-f0dd14484ef7
>   if-match: "7"
< 412 {"code":"failedPrecondition","message":"etag mismatch","details":[{"@type":"type.googleapis.com/docker.sandboxes.v1.EtagMismatch","currentEtag":"\"8\""}]}
PreconditionError failedPrecondition 412
details: [{"@type":"type.googleapis.com/docker.sandboxes.v1.EtagMismatch","currentEtag":"\"8\""}]
```

The rules for direct requests:

- Send the etag "exactly as returned, including its quotes" (from the docs): `If-Match: "8"`, not `If-Match: 8`.
- "A missing required header returns HTTP 428, and a stale etag returns HTTP 412" (from the docs). Deletion and updates require it.
- After a 412, read again "and decide whether your change is still appropriate" (from the docs). Someone else may have already done it.
- "Use a different idempotency key for a request with an updated etag" (from the docs). It's a new request, not a retry of the refused one.

The only field you can change on an existing sandbox is its label: `PATCH /v1/sandboxes/{sandbox}` "changes only the display label under the observed etag" (from the spec), and it requires an `Idempotency-Key`.

## Lifetime: timeouts, renewal and resume

A cloud sandbox should end on its own if your program forgets it. `lifecycle` sets that when you create it:

```typescript
const sandbox = await client.create(
  {
    displayName: name,
    image,
    lifecycle: {
      timeoutMs: lifeSeconds * 1_000,
      onTimeout: stopOnTimeout ? 'stop' : 'delete',
    },
  },
  { timeoutMs: 300_000, idempotencyKey: requestId },
);
return sandbox.waitUntilRunning();
```

(from the docs)

The first `timeoutMs` is the sandbox's lifetime. The second, in the options, is how long this call waits. They're unrelated: "ending a client wait does not delete the sandbox" (from the docs).

`onTimeout` picks what happens at the deadline:

| Action | At expiry (from the spec) |
| --- | --- |
| `delete` | deletes the sandbox. This is the default. |
| `stop` | applies the sandbox's persisted stop guarantee |
| `restart` | "Preserves memory through backend-managed stop/resume cycles at expiry. Requires memory preservation and the always-on entitlement." Its timeout must be at least one hour. |
| `keep` | a deprecated alias for `restart` |

The default is `delete`, so a sandbox with a timeout and no `onTimeout` loses its files. Pick `stop` if the files should outlive the deadline.

### Renewing

```js
await fresh.renewTimeout({ timeoutMs: 60 * 60 * 1000 });
```

```text
> POST https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab/renew-timeout
>   authorization: Bearer labtoken
>   content-type: application/json
>   {"timeout":"3600s"}
< 200 {"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","displayName":"lab-shell","core":{"status":"running","createdAt":"2026-09-29T08:00:00Z","etag":"\"5\"","imageRef…
```

- The body is the new remaining time, `"3600s"`, "from the time the service accepts the renewal, not an increment to add to the existing deadline" (from the docs).
- "Renewal can only extend the lifetime; it cannot shorten it" (from the docs).
- The request carries no idempotency key and no `If-Match`.
- Don't renew a `restart` sandbox. The service manages its timeouts.

### Reading what the service recorded

The sandbox's `effectiveFeatures.timeouts` has what was accepted: `onTimeout`, `autoResume`, `initialTimeout`, `expiresAt` and `resumeTimeout`. `expiresAt` "is present only while a deadline is armed, not before first readiness or while stopped" (from the spec).

### Resume on demand

`lifecycle: { autoResume: true }` lets a request to a published port start a stopped sandbox. It suits a web app used now and then. "Omit the value when you want the service default; explicitly set false to disable it" (from the docs). An absent value is unknown, not `false`: the docs' example throws when neither `effectiveFeatures.lifecycle.autoResume` nor `effectiveFeatures.timeouts.autoResume` is set. It doesn't bring back a deleted sandbox, and "endpoint authorization still precedes any wake-up" (from the spec).

### Stopped sandboxes still count

"Stopping a sandbox releases its concurrency slot unless the sandbox is configured as always-on. Restarting a stopped sandbox requires a concurrency slot. A stopped sandbox still counts toward the stored sandbox quota" (from the docs). The defaults are 10 concurrent and 50 stored sandboxes per account. Delete what you're done with.

```quiz
id: api-stale-handle
question: "Your program holds `sandbox`, read at etag `\"3\"`. It calls `const s2 = await sandbox.stop()`, waits with `s2.waitUntilStopped()`, then calls `sandbox.delete()`. What happens?"
options:
  - text: "412: `sandbox` still sends `If-Match: \"3\"`, but the sandbox has moved on. Delete through the handle the wait returned, or `refresh()` first"
    correct: true
  - text: "It deletes the sandbox; handles update themselves"
    why: "They don't. `stop()` and each waiter return a new handle. \"older handles do not update themselves\" (from the docs)."
  - text: "428, because `delete` needs an etag"
    why: "The SDK always sends `If-Match` from the handle, so the header is there. It's just stale."
  - text: "It deletes the sandbox, because `force` isn't set and stopped sandboxes don't need an etag"
    why: "Deletion always requires `If-Match`, whatever the state."
explain: "Every action and wait returns a new handle with the new etag. Keep using the newest one, or call `refresh()`. A 412 means someone, maybe you, changed the sandbox since that handle was read."
```

## Processes

A sandbox handle has a `processes` collection. There are three ways to run something, and a few ways to deal with it afterward.

### `run`: start, wait, collect

`processes.run({ args }, { timeoutMs })` is the usual one. You saw its requests earlier: create a process, then read output until it exits. Here it is against the lab stand-in with three argument vectors. Save it as `argv.mjs`:

```js
import { client } from './lab.mjs';

const sandbox = await client.get('sandboxes/sbx_01lab');
for (const args of [['echo', 'Hello from Docker Sandboxes'], ['npm test'], ['npm', 'test']]) {
  const result = await sandbox.processes.run({ args }, { timeoutMs: 60_000 });
  console.log(JSON.stringify(args), '-> exit', result.exitCode, '| stdout', JSON.stringify(result.stdout), '| stderr', JSON.stringify(result.stderr));
}
await client.close();
```

```console runnable
$ ./run.sh argv.mjs
["echo","Hello from Docker Sandboxes"] -> exit 0 | stdout "Hello from Docker Sandboxes\n" | stderr ""
["npm test"] -> exit 127 | stdout "" | stderr "no program named \"npm test\"\n"
["npm","test"] -> exit 1 | stdout "tests 42, pass 41, fail 1\n" | stderr ""
$ jq -c '{method,host,path,body,status}' requests.jsonl
{"method":"GET","host":"connect.docker.com","path":"/v1/sandboxes/sbx_01lab","body":null,"status":200}
{"method":"POST","host":"connect.docker.com","path":"/v1/sandboxes/sbx_01lab/endpoint-credentials","body":{"permissions":["sandboxesExec"]},"status":200}
{"method":"POST","host":"sbx-01lab.sandboxes.example","path":"/v1/processes","body":{"cmd":["echo","Hello from Docker Sandboxes"]},"status":201}
{"method":"GET","host":"sbx-01lab.sandboxes.example","path":"/v1/processes/p_01lab/output","body":null,"status":200}
{"method":"POST","host":"sbx-01lab.sandboxes.example","path":"/v1/processes","body":{"cmd":["npm test"]},"status":201}
{"method":"GET","host":"sbx-01lab.sandboxes.example","path":"/v1/processes/p_02lab/output","body":null,"status":200}
{"method":"POST","host":"sbx-01lab.sandboxes.example","path":"/v1/processes","body":{"cmd":["npm","test"]},"status":201}
{"method":"GET","host":"sbx-01lab.sandboxes.example","path":"/v1/processes/p_03lab/output","body":null,"status":200}
```

- **`args` is an argument vector, not a command line.** `['npm test']` asks for a program whose name is `npm test`, space included. The stand-in answered exit 127 with its own message, as a real system would fail to find it. "Arguments are not shell syntax. For pipes, redirection, or variable expansion, run `sh -c` with your script as the next argument" (from the docs): `['sh', '-c', 'npm test | tee test.log']`.
- **None of the three threw.** The failed commands are exit codes 127 and 1 in a successful result. Check `result.exitCode` every time.
- **One credential served all three.** The SDK got a `sandboxesExec` token once, from `connect.docker.com`, and reused it for every request to the sandbox's host.
- **Each create got its own idempotency key**, not shown here. They're in `requests.jsonl` as `idempotencyKey`.

The result object has `exitCode`, `stdout`, `stderr`, `incomplete` and `process`, the process handle.

About time limits:

- "Without `timeoutMs`, the overall run has no timeout. Individual requests to create the process and read its output have a 30-second timeout" (from the docs). A command that hangs holds your program forever unless you pass one.
- "Timing out or canceling the call stops local waiting. It doesn't kill the process in the sandbox" (from the docs). After a timeout, the process may still be running. The error keeps its identity in `ResourceWaitError.resource`, so you can find it rather than start it twice.
- `processes.run()` is never retried by the SDK: "`processes.run()`, raw streams and Governance mutations are never replayed" (from the README).

A process request takes more than `cmd`. From the spec's `CreateProcessRequest`:

| Field | What it does |
| --- | --- |
| `cmd` | the argument vector, at least one item |
| `env` | environment variables added for this process |
| `workingDir` | the working directory |
| `user` | the user to run as |
| `pty` | a pseudo-terminal, with an `initialSize` of `rows` and `cols` |
| `session` | "an optional opaque session tag stored verbatim" |
| `label` | "unique within the sandbox"; the server makes one up if you don't |

`env` changes only that one process. The docs show it by running `printenv` with and without the override. With the lab, this program sent:

```js
await sandbox.processes.run({ args: ['printenv', 'STAGE'], env: { STAGE: 'nightly' } }, { timeoutMs: 60_000 });
console.log('sent:', JSON.stringify(requests.findLast((r) => r.path === '/v1/processes').body));
```

```text
sent: {"cmd":["printenv","STAGE"],"env":{"STAGE":"nightly"}}
```

"The override belongs to the process request and does not change the sandbox's environment for later commands" (from the docs). Credentials don't belong there; they belong in stored secrets.

### `exec`: one request

For a short command, the sandbox API also has `POST /v1/processes/exec`, which "runs a command to completion" (from the spec) and returns its output in one reply. The SDK reaches it through an endpoint client:

```typescript
const endpoint = await sandbox.endpointClient(['sandboxesExec'], 'exec');
try {
  const result = await endpoint.api.exec({ body: { cmd: args } });
  return {
    exitCode: result.exitCode ?? 0,
    stdout: new TextDecoder().decode(result.stdout),
    stderr: new TextDecoder().decode(result.stderr),
    incomplete: result.incomplete ?? false,
  };
} finally {
  await endpoint.close();
}
```

(from the docs)

- **`endpointClient(['sandboxesExec'], 'exec')`** gets a token with that permission and checks the endpoint advertises the `exec` capability.
- **`stdout` and `stderr` are bytes.** `TextDecoder` turns them into text.
- **`incomplete`** "is true when the combined capture limit forced stdout and/or stderr to discard some of the command's real output" (from the spec). The exit code is still real. Check this before trusting the output.
- **`endpoint.close()`** releases that client.

### `start` and `connect`: streaming

For long output or progress, start the process and read its events as they come:

```typescript
const process = await sandbox.processes.start(
  { args },
  { idempotencyKey: requestId },
);
const connection = await process.connect();
try {
  for await (const event of connection) {
    if (event.type === 'chunk') write(event.data ?? new Uint8Array());
    if (event.type === 'exited') return event.exitCode ?? 0;
  }
  throw new Error(
    `Output of ${process.name} ended before the command exited`,
  );
} finally {
  await connection.close();
}
```

(from the docs)

- **`start()`** creates the process and returns its handle without waiting. Give it your own idempotency key, so a retry after a lost reply finds the same process.
- **`connect()`** opens a WebSocket session to it. The spec's `interact` operation: "one InteractRequest per inbound text frame and one ProcessOutput per outbound one".
- **Events** are `chunk`, with `data` bytes and a `streamSequence`, and `exited`, with the `exitCode`.
- **A stream that ends without `exited`** is "an incomplete observation, not proof of success" (from the docs). That's why the loop throws after it.
- **`connection.close()`** detaches. "Closing a connection and terminating the process are separate actions" (from the docs).

Connections recover on their own: "`process.connect()` automatically reconnects while you consume output after a temporary disconnect. It resumes after the last chunk delivered to your iterator, without restarting the process or replaying input. Each recovery episode has a 30-second budget" (from the README). Pass `{ reconnect: false }` or `{ reconnectTimeoutMs: 60_000 }` as the second argument to change that. Setting it up takes up to 30 seconds, "but an attached process session has no default lifetime limit" (from the README).

### A terminal

An interactive program needs a pseudo-terminal:

```typescript
return sandbox.processes.start(
  { args, pty: { initialSize: { rows: 40, cols: 120 } } },
  { idempotencyKey: requestId },
);
```

(from the docs)

Then connect, `connection.write(bytes)` to type, and `connection.closeStdin()` when input is done. With a PTY, output arrives as one merged stream, `pty`, instead of `stdout` and `stderr`. "Input is never replayed; if a write fails, check the process before sending that input again" (from the docs).

### Resuming from your own position

Automatic recovery resumes after the last chunk *delivered*. If your program restarts, or hands output to another system, keep your own position:

```typescript
const connection = await process.connect({ resumeFrom });
let lastSequence = BigInt(resumeFrom);
try {
  for await (const event of connection) {
    if (event.type === 'chunk') {
      write(
        event.data ?? new Uint8Array(),
        (lastSequence = BigInt(event.streamSequence ?? '0')),
      );
    }
  }
  return lastSequence;
} finally {
  await connection.close();
}
```

(from the docs)

`streamSequence` is a 64-bit integer sent as a string, hence `BigInt`. `resumeFrom: 0` means from the start, and "Missing output after this point fails with FAILED_PRECONDITION" (from the spec): the sandbox keeps only so much. Save the position only after you've handled that chunk, and keep it with the process name: "A cursor from one process cannot identify output from another" (from the docs).

### Finding a process you lost

A new command can repeat side effects. Look for the old one first. List processes with a filter; "the portable fields are session and state" (from the spec):

```js
const current = await sandbox.refresh();
const found = await current.processes.all({ filter: 'label=build,state=running' }).collect();
console.log('found:', found.map((x) => `${x.name} pid ${x.pid} ${x.state} last ${x.lastStreamSequence}`));
```

```text
> GET https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab
>   authorization: Bearer labtoken
< 200 {"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","core":{"status":"running","createdAt":"2026-09-29T08:00:00Z","etag":"\"5\"","imageRef":"python:3.12","resources…
> POST https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab/endpoint-credentials
>   authorization: Bearer labtoken
>   content-type: application/json
>   {"permissions":["sandboxesExec"]}
< 200 {"token":"endpoint-labtoken","expireTime":"2026-09-29T15:26:50.400Z","permissions":["sandboxesExec"],"sandbox":"sandboxes/sbx_01lab","audience":"sbx-01lab.sandb…
> GET https://sbx-01lab.sandboxes.example/api/v1/processes?filter=label%3Dbuild%2Cstate%3Drunning
>   authorization: Bearer endpoint-labtoken
< 200 {"processes":[{"name":"processes/p_07lab","uid":"p_07lab","pid":77,"state":"running","lastStreamSequence":"12","label":"build"}],"nextPageToken":""}
found: [ 'processes/p_07lab pid 77 running last 12' ]
```

- The filter went as one query parameter, `filter=label=build,state=running`, URL-encoded. The terms are "comma-separated exact-match field=value terms" (from the spec). The docs' recipe filters on `session=…,state=running`, a tag you set with `session` when you started the process. This sandbox's endpoint also accepted `label`.
- This is the call that failed in the capabilities section. It worked after the endpoint advertised `listProcesses` and the program called `refresh()`.
- The reply has `lastStreamSequence: "12"`, so you can `process.connect({ resumeFrom: process.lastStreamSequence })`.
- `state` is `running` or `exited`. "An empty list means no running process matched. It does not prove that the original command never started: it may have exited" (from the docs).

When `start()` is retried with the same key, the reply's `receiptKind` tells you which you got: `fresh` means "this Process was assembled for this specific accepted request", and `replay` means "the backend returned the retained result of an earlier accepted request" (from the spec).

### Signals

```typescript
const process = await sandbox.processes.get(name);
await process.signal(signal);
```

(from the docs)

The spec's signals are `term` (graceful termination), `kill` (immediate), `int`, `hup`, `quit`, `usr1` and `usr2`. Prefer `term` "when the process should clean up its own files" (from the docs). A signal isn't covered by an idempotency key: sending it twice sends it twice.

## Files

The `files` collection reads and writes inside the sandbox, through its endpoint. Paths are absolute paths in the sandbox, not on your machine.

A write and a read, against the printing stand-in:

```js
const info = await sandbox.files.write('/tmp/message.txt', 'Hello\n');
console.log('write returned:', JSON.stringify(info));
console.log('read returned:', JSON.stringify(await sandbox.files.read('/tmp/message.txt', { encoding: 'utf8' })));
```

```text
…
> POST https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab/endpoint-credentials
>   authorization: Bearer labtoken
>   content-type: application/json
>   {"permissions":["sandboxesFilesWrite"]}
< 200 {"token":"endpoint-labtoken","expireTime":"2026-09-29T15:26:49.081Z","permissions":["sandboxesFilesWrite"],"sandbox":"sandboxes/sbx_01lab","audience":"sbx-01lab…
> PUT https://sbx-01lab.sandboxes.example/api/v1/files/content?path=%2Ftmp%2Fmessage.txt
>   authorization: Bearer endpoint-labtoken
>   content-type: application/octet-stream
>   Hello

< 200 {"info":{"path":"/tmp/message.txt","size":"6","mode":420,"isDir":false}}
write returned: {"info":{"path":"/tmp/message.txt","size":"6","mode":420,"isDir":false}}
> POST https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab/endpoint-credentials
>   authorization: Bearer labtoken
>   content-type: application/json
>   {"permissions":["sandboxesFilesRead"]}
< 200 {"token":"endpoint-labtoken","expireTime":"2026-09-29T15:26:49.089Z","permissions":["sandboxesFilesRead"],"sandbox":"sandboxes/sbx_01lab","audience":"sbx-01lab.…
> GET https://sbx-01lab.sandboxes.example/api/v1/files/content?path=%2Ftmp%2Fmessage.txt
>   authorization: Bearer endpoint-labtoken
< 200 6 bytes of application/octet-stream
read returned: "Hello\n"
```

- **A write needs `sandboxesFilesWrite` and a read needs `sandboxesFilesRead`.** The SDK asked for each token separately.
- **`PUT /v1/files/content?path=…`** sent the raw bytes as `application/octet-stream`. The path is a query parameter.
- **The reply's `info`** has the `size` as a string, `"6"`, and `mode: 420`. That's decimal for octal `0644`.
- **`GET /v1/files/content`** returned the bytes, and `{ encoding: 'utf8' }` made them a string.

A directory, its metadata, and removing it:

```js
await sandbox.files.mkdir('/workspace/out', { mode: 0o755, parents: true });
console.log('stat:', JSON.stringify((await sandbox.files.stat('/workspace/out')).info));
console.log('remove:', JSON.stringify(await sandbox.files.remove('/workspace/out', { recursive: true })));
```

```text
…
> PUT https://sbx-01lab.sandboxes.example/api/v1/files/directories
>   authorization: Bearer endpoint-labtoken
>   content-type: application/json
>   {"mode":493,"parents":true,"path":"/workspace/out"}
< 200 {"info":{"path":"/workspace/out","mode":493,"isDir":true}}
…
> GET https://sbx-01lab.sandboxes.example/api/v1/files/stat?path=%2Fworkspace%2Fout
>   authorization: Bearer endpoint-labtoken
< 200 {"info":{"path":"/workspace/out","mode":493,"isDir":true,"size":"4096"}}
stat: {"path":"/workspace/out","mode":493,"isDir":true,"size":"4096"}
> DELETE https://sbx-01lab.sandboxes.example/api/v1/files?path=%2Fworkspace%2Fout&recursive=true
>   authorization: Bearer endpoint-labtoken
< 200 {}
remove: {}
```

- **`mode: 0o755`** went as `493`, its decimal value. JSON has no octal.
- **`parents: true`** creates missing parent directories, like `mkdir -p`.
- **`remove(…, { recursive: true })`** is `DELETE /v1/files?path=…&recursive=true`. Its result can have a `failedPath`: "Check the result for a failed path rather than assuming that every requested removal succeeded" (from the docs).

The rest of the collection:

| Method | Operation | Use it for |
| --- | --- | --- |
| `files.write(path, text)` | `PUT /v1/files/content` | a small text file |
| `files.upload(path, bytes, { mode })` | `POST /v1/files/upload` | binary or streamed content, with a mode |
| `files.read(path, { encoding, maxBytes })` | `GET /v1/files/content` | a small file into memory, bounded by `maxBytes` |
| `files.download(path)` | `GET /v1/files/download` | a large file as a stream of chunks; close it when done |
| `files.all(path)` | `GET /v1/files` | a directory's entries, page by page |
| `files.stat(path)` | `GET /v1/files/stat` | one path's metadata |
| `files.mkdir(path, { mode, parents })` | `PUT /v1/files/directories` | a directory |
| `files.move(from, to)` | `POST /v1/files/move` | a rename inside the sandbox |
| `files.remove(path, { recursive })` | `DELETE /v1/files` | a file or tree |

Partial transfers are real. "A failed upload may have written some data. Inspect the destination before retrying", and a download is complete "only when it ends successfully" (from the docs). File writes aren't covered by idempotency keys either. In a browser, the SDK supports "raw file reads where the service permits cross-origin requests. Streaming uploads and multipart transfers require Node.js" (from the README).

## Ports

A published port gives an app inside the sandbox an HTTPS URL:

```js
const port = await sandbox.ports.create({ number: 8080, protocol: 'tcp' }, { idempotencyKey: 'job-42-port-8080' });
console.log('published:', port.name, port.url);
console.log('listed:', (await sandbox.ports.list()).published.map((x) => x.url));
await port.delete();
```

```text
> POST https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab/ports
>   authorization: Bearer labtoken
>   content-type: application/json
>   idempotency-key: job-42-port-8080
>   {"port":{"number":8080,"protocol":"tcp"}}
< 201 {"name":"sandboxes/sbx_01lab/ports/8080","number":8080,"protocol":"tcp","url":"https://8080-sbx-01lab.sandboxes.example","etag":"\"1\""}
published: sandboxes/sbx_01lab/ports/8080 https://8080-sbx-01lab.sandboxes.example
> GET https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab/ports
>   authorization: Bearer labtoken
< 200 {"published":[{"name":"sandboxes/sbx_01lab/ports/8080","number":8080,"protocol":"tcp","url":"https://8080-sbx-01lab.sandboxes.example","etag":"\"1\""}]}
listed: [ 'https://8080-sbx-01lab.sandboxes.example' ]
> DELETE https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab/ports/8080
>   authorization: Bearer labtoken
>   if-match: "1"
< 204
```

- **Ports are management calls**, on `connect.docker.com`, with your account token.
- **The reply is 201** with the port's own name, `sandboxes/sbx_01lab/ports/8080`, and a `url`. The URL shape here is the stand-in's. "Use the URL returned by the service rather than constructing a hostname" (from the docs).
- **`protocol`** is `tcp`, the only value, and `number` is 1 to 65535.
- **The port has its own etag**, and `port.delete()` sent it.

What a port is and isn't:

- It's "HTTP application access, not a general-purpose TCP tunnel" (from the docs).
- It's public: "Docker account authentication does not protect the application URL. Configure authentication in your application before exposing sensitive data, and never send your Docker account token to that URL" (from the docs).
- It doesn't start anything. Bind the app to `0.0.0.0` inside the sandbox, and check it's ready yourself.
- "Stopping the sandbox does not remove its port publications. Deleting the sandbox does" (from the docs).

## Secrets, volumes, snapshots and clones

These resources live beside sandboxes, with their own names and lifetimes.

### Secrets

A stored secret is a credential a sandbox can use without seeing it in its environment. Create one, list them, rotate it:

```js
const created = await client.secrets.create({ displayName: 'anthropic-key', serviceType: 'anthropic', token: { value: 'sk-ant-labonly' } }, { idempotencyKey: 'store-anthropic-key' });
console.log('created:', created.constructor.name, created.name, created.type, '| has a value field:', 'token' in created.resource);
const all = await client.secrets.all().collect();
console.log('listed:', all.map((s) => `${s.name} ${s.displayName} ${s.serviceType}`));
const rotated = await created.update({ serviceType: 'anthropic', token: { value: 'sk-ant-labonly-2' } }, { idempotencyKey: 'rotate-anthropic-key-2' });
console.log('rotated:', rotated.etag);
```

```text
> POST https://connect.docker.com/sandboxes/v1/secrets
>   authorization: Bearer labtoken
>   content-type: application/json
>   idempotency-key: store-anthropic-key
>   {"displayName":"anthropic-key","serviceType":"anthropic","token":{"value":"sk-ant-labonly"}}
< 201 {"name":"secrets/sec_01lab","uid":"sec_01lab","displayName":"anthropic-key","serviceType":"anthropic","type":"token","createdAt":"2026-09-29T08:00:00Z","updated…
created: Secret secrets/sec_01lab token | has a value field: false
> GET https://connect.docker.com/sandboxes/v1/secrets
>   authorization: Bearer labtoken
< 200 {"secrets":[{"name":"secrets/sec_01lab","uid":"sec_01lab","displayName":"anthropic-key","serviceType":"anthropic","type":"token","createdAt":"2026-09-29T08:00:0…
listed: [ 'secrets/sec_01lab anthropic-key anthropic' ]
> PUT https://connect.docker.com/sandboxes/v1/secrets/sec_01lab
>   authorization: Bearer labtoken
>   content-type: application/json
>   idempotency-key: rotate-anthropic-key-2
>   if-match: "1"
>   {"serviceType":"anthropic","token":{"value":"sk-ant-labonly-2"}}
< 200 {"name":"secrets/sec_01lab","uid":"sec_01lab","displayName":"anthropic-key","serviceType":"anthropic","type":"token","createdAt":"2026-09-29T08:00:00Z","updated…
rotated: "2"
```

- **`serviceType`** names the provider, like `anthropic`. It has to match the agent: "A token for one provider does not authenticate another agent" (from the docs).
- **The value goes in once and never comes back.** The stand-in's reply mirrors the real one: metadata only, no `token`. "Secret reads return metadata only, so keep the original credential in your secret manager if you need it elsewhere" (from the docs).
- **An update is a `PUT` with `If-Match`**, and it "replaces the record's writable content. Send the service type again instead of assuming omitted values are preserved" (from the docs).
- The spec's secret types are `token`, `oauthRefresh`, `custom`, `registryV2` and `hostResolved`. "Secret material is never returned" (from the spec).

To use it, attach its **name** when you create the sandbox: `storage: { secrets: ['secrets/sec_01lab'] }`. "Passing a secret's display name instead of its resource name will not select it" (from the docs). A kit's `credentials` section, like the `github` one you decoded, says where the value is injected. Attaching happens at creation only.

Deleting a secret "is not a substitute for revoking a leaked credential with its provider" (from the docs).

One secret is special. `client.identity.exchangeDockerCredential({ idToken })` takes a fresh Docker OpenID Connect identity token, and "The service stores the resulting credential as `secrets/docker`, replacing its previous value" (from the docs). That's a Docker credential for workloads inside sandboxes. It has nothing to do with how your program signs in. The identity token is single-use.

### Volumes

A volume keeps data after its sandbox is deleted:

```js
const volume = await client.volumes.create({ displayName: 'project-data' }, { idempotencyKey: 'project-data-volume' });
console.log('volume:', volume.name, volume.displayName);
```

```text
> POST https://connect.docker.com/sandboxes/v1/volumes
>   authorization: Bearer labtoken
>   content-type: application/json
>   idempotency-key: project-data-volume
>   {"displayName":"project-data"}
< 201 {"name":"volumes/vol_01lab","uid":"vol_01lab","displayName":"project-data","createdAt":"2026-09-29T08:00:00Z","etag":"\"1\""}
volume: volumes/vol_01lab project-data
```

Mount it at creation with `storage: { volumes: [{ volume: 'volumes/vol_01lab', target: '/workspace/data' }] }`, which became `features.managedVolumes.attachments` in the create request you read earlier. The rules:

- The target is an absolute path, and mounts can't overlap.
- The only attachment mode is exclusive: "release the first sandbox before attaching the volume to another one" (from the docs).
- "Volume access must be enabled for your account; memory-snapshot images do not support volume attachment" (from the docs).
- Files outside the mount stay on the sandbox's own disk and go when it goes.
- Delete the sandbox first, then `volume.delete()`. That "permanently removes its contents" (from the docs).

### Snapshots

A snapshot saves a sandbox's state, and restoring it makes a new sandbox:

```js
const snapshot = await (await fresh.snapshot({ displayName: 'before-upgrade', captureMode: 'disk' }, { idempotencyKey: 'job-42-snapshot' })).waitUntilReady({ pollIntervalMs: 10 });
console.log('snapshot:', snapshot.name, snapshot.status, snapshot.captureMode);
```

```text
> POST https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab/snapshots
>   authorization: Bearer labtoken
>   content-type: application/json
>   idempotency-key: job-42-snapshot
>   {"captureMode":"disk","displayName":"before-upgrade"}
< 202 {"name":"snapshots/snap_01lab","uid":"snap_01lab","displayName":"before-upgrade","status":"creating","captureMode":"disk","sandbox":"sandboxes/sbx_01lab","creat…
> GET https://connect.docker.com/sandboxes/v1/snapshots/snap_01lab
>   authorization: Bearer labtoken
< 200 {"name":"snapshots/snap_01lab","uid":"snap_01lab","displayName":"before-upgrade","status":"creating","captureMode":"disk","sandbox":"sandboxes/sbx_01lab","creat…
> GET https://connect.docker.com/sandboxes/v1/snapshots/snap_01lab
>   authorization: Bearer labtoken
< 200 {"name":"snapshots/snap_01lab","uid":"snap_01lab","displayName":"before-upgrade","status":"ready","captureMode":"disk","sandbox":"sandboxes/sbx_01lab","createdA…
snapshot: snapshots/snap_01lab ready disk
```

- The request goes under the sandbox, but the snapshot is its own resource, `snapshots/snap_01lab`, read at `/v1/snapshots/…`.
- **`captureMode`** is `disk`, or `all` for memory and disk, which "requires memory-capture support" (from the spec). Unset means disk only.
- **Its states** are `creating`, `ready`, `failed` and `deleted`. `waitUntilReady()` read it until `ready`.
- "Snapshots can contain credentials and private project data" (from the docs). Guard them like secrets.

Then `snapshot.restore({ displayName }, { idempotencyKey })` creates a new sandbox from it and returns its handle. "Restoration does not replace it": the source keeps running or stays deleted, and the new sandbox needs its own cleanup. `client.snapshots.all({ sandbox: name })` lists a sandbox's snapshots. `snapshot.delete()` "is refused while a sandbox restored from it is still running" (from the docs).

### Clones

The cookbook's "clone" is a configuration copy: read the source's `core`, and create a new sandbox with its image and environment.

```typescript
const copy = await client.create(
  {
    displayName: name,
    ...(core.image
      ? { image: core.image, agent: core.agent }
      : {
          imageRef: core.imageRef!,
          resources: core.resources,
        }),
    environment: core.environment,
  },
  { timeoutMs: 300_000, idempotencyKey: requestId },
);
return copy.waitUntilRunning();
```

(from the docs)

"This is a limited configuration copy, not a complete clone. It does not copy kits, attached policies, secrets, volumes, files, or process state" (from the docs). For files, use a snapshot. For an agent environment, launch the same kit with the same options.

## Network policy, MCP and SSH

### Personal network policies

Policies live in Docker's governance service, not the Sandboxes API. The SDK reaches it with the same credentials at `https://hub.docker.com/rpc`, through Connect RPC calls. Create, list, update and delete a policy:

```js
const policy = await client.governance.policies.create({
  name: 'project-network', policyType: 'POLICY_TYPE_ALLOWLIST',
  allowlist: { rules: [{ type: 'ALLOWLIST_RULE_TYPE_NETWORK', name: 'pypi', actions: ['ALLOWLIST_ACTION_NET_CONNECT_TCP'],
    resources: ['pypi.org:443', 'files.pythonhosted.org:443'], decision: 'ALLOWLIST_DECISION_ALLOW' }] },
});
console.log('created:', policy.id, policy.status);
console.log('listed:', (await client.governance.policies.list()).map((p) => p.name));
const updated = await client.governance.policies.update(policy.id, { description: 'Network access for this project' }, { updateMask: 'description' });
await client.governance.policies.delete(policy.id);
```

```text
> POST https://hub.docker.com/rpc/docker.governance.policyconfig.v1.UserPolicyManagementService/CreatePolicy
>   authorization: Bearer eyJhbGciOiJub25lIiwidHlwIjoiSldUIn0.eyJzdWIiOiJsYWItdXNlciIsImV4cCI6MTc5MDY2NzUyOH0.labsig
>   content-type: application/json
>   {"policy":{"name":"project-network","policyType":"POLICY_TYPE_ALLOWLIST","allowlist":{"rules":[{"type":"ALLOWLIST_RULE_TYPE_NETWORK","name":"pypi","actions":["ALLOWLIST_ACTION_NET_CONNECT_TCP"],"resources":["pypi.org:443","files.pythonhosted.org:443"],"decision":"ALLOWLIST_DECISION_ALLOW"}]}}}
< 200 {"policy":{"name":"project-network","policyType":"POLICY_TYPE_ALLOWLIST","allowlist":{"rules":[{"type":"ALLOWLIST_RULE_TYPE_NETWORK","name":"pypi","actions":["A…
created: pol_01lab POLICY_STATUS_ACTIVE
> POST https://hub.docker.com/rpc/docker.governance.policyconfig.v1.UserPolicyManagementService/ListPolicies
…
>   {}
…
listed: [ 'project-network' ]
> POST https://hub.docker.com/rpc/docker.governance.policyconfig.v1.UserPolicyManagementService/UpdatePolicy
…
>   {"policy":{"description":"Network access for this project","id":"pol_01lab"},"updateMask":"description"}
…
> POST https://hub.docker.com/rpc/docker.governance.policyconfig.v1.UserPolicyManagementService/DeletePolicy
…
>   {"policyId":"pol_01lab"}
…
```

- **Every call is a `POST`** to `/rpc/<service>/<method>`, with a JSON body. That's Connect RPC, not REST.
- **A rule** has a `type` (network), a `name`, `actions` (TCP connect), `resources` as `host:port`, and a `decision`.
- **`updateMask: 'description'`** names the fields the update touches. Without a mask, "An update replaces the definition rather than appending rules" (from the docs).
- **Governance mutations aren't retried or replayed.** "Personal-policy mutations are not automatically replayed, so inspect the current state after an uncertain result before trying again" (from the docs).
- One trap: "Set `status: 'POLICY_STATUS_ACTIVE'` on both the policy and its replacement. Although the SDK type makes this field optional, the service rejects omitted or other values with `unimplemented`" (from the docs). The stand-in above didn't enforce that.
- These are the signed-in user's own policies, "not organization-wide administration" (from the docs).

Attach policies by ID when you create a sandbox: `network: { policyIds: ['pol_01lab'] }`, which became the top-level `policyIds`. "Attached policies restrict access alongside account policy, so they cannot grant access that your account denies" (from the docs). Allow the model provider and package registries the workload needs.

To see what's in force, `sandbox.networkPolicies.get()` returns the effective rules with their origins. `sandbox.networkPolicies.logs.all({ filter: 'domain=network' })` lists recent allow and deny decisions with destination, reason and count. "An empty result means no matching entries were returned; it does not prove that a destination is reachable" (from the docs).

### An MCP gateway

A sandbox can get a managed MCP gateway with servers from the Docker MCP Catalog, set at creation:

```typescript
const sandbox = await client.kits.launch(
  kitName,
  {
    resources: { cpus: 2, memoryMib: 4096 },
    mcp: { servers, static: true },
    storage: { secrets },
  },
  { timeoutMs: 300_000 },
);
return sandbox.waitUntilRunning();
```

(from the docs)

- **`servers`** are catalog IDs, "not display names invented by your application" (from the docs).
- "To add a gateway to an existing sandbox, recreate the sandbox with MCP configured. There is no separate gateway start or stop operation" (from the docs).
- **The gateway is a resource**, `sandboxes/{sandbox}/mcp-gateway`. Read it with `client.getMcpGateway({ name })`, and wait with `client.mcpGateway(observed).waitFor(['ready', 'failed'])` before using its `url`.
- **`sandbox.mcp.servers.add({ server })`** adds a server to a ready gateway. Adding one twice doesn't add a copy.
- **Servers that need sign-in** go through `client.mcp.authorizations.authorize({ server, forceReauth })`, which gives an authorization URL to show the person. "Only an authorized result means the credential is ready" (from the docs).

### SSH

```typescript
return sandbox.ssh.issueCertificate({
  publicKey,
  ttlMs: lifeSeconds * 1_000,
});
```

(from the docs)

You send your public key and get back a short-lived certificate and the connection details. "Keep the private key on your machine; send only the public key to Docker" (from the docs). The call doesn't start SSH; you do, with the certificate beside the private key.

```quiz
id: api-argv
question: "`sandbox.processes.run({ args: ['pytest -q'] })` returns without throwing, with `exitCode` 127. What went wrong?"
options:
  - text: "`args` is an argument vector, so it looked for a program named `pytest -q`. Use `['pytest', '-q']`, or `['sh', '-c', 'pytest -q']` for shell syntax"
    correct: true
  - text: "The SDK call failed and should have thrown"
    why: "The request, the process and the output read all worked. The command failed, which is an exit code in a successful result."
  - text: "`pytest` isn't allowed without `timeoutMs`"
    why: "`timeoutMs` only bounds how long your program waits. Without it, the run has no overall deadline."
  - text: "The sandbox needs `sh -c` for every command"
    why: "Only for shell syntax: pipes, redirection, variables. A plain program with arguments runs directly."
explain: "Each item in `args` is one argument, and the first is the program. The API's field is `cmd`, \"the argv vector\" (from the spec). Always check `exitCode`: a successful call can carry a failed command."
```

## Errors and retries

There are three kinds of failure, and they need different handling:

1. **A request fails.** The SDK throws a `SandboxesError`, usually a `RequestError` with the API's `code`.
2. **A wait fails.** A waiter throws `ResourceWaitError`, also exported as `WaitError`, with the last resource it saw.
3. **A command fails.** Nothing throws. The result has a nonzero `exitCode`.

"A failed create, an interrupted wait, and an expired client deadline do not have the same cleanup outcome" (from the docs).

### Codes and classes

API errors are JSON with a `code`, a `message`, and optional typed `details`. The code says what to do:

| Code | What to do |
| --- | --- |
| `invalidArgument` | Correct the malformed request or unsupported value before retrying. |
| `unauthenticated` | Obtain a valid credential to replace the missing, invalid, or expired one. |
| `permissionDenied` | Check that your credentials have permission for the action. |
| `notFound` | Check the resource name and request URL. Cloud also returns this code for routes it doesn't serve. |
| `failedPrecondition` | Check the resource state, required features, and any `If-Match` header. |
| `resourceExhausted` | Check the error details for a quota, rate limit, or request-size limit. |
| `unimplemented` | Check whether the backend supports the requested feature. |
| `unavailable` | Retry after a delay, once you know the retry won't duplicate work. |

(from the docs)

"Several codes share an HTTP status, so the status alone might not explain the failure" (from the docs). `failedPrecondition` came back as 409, 412 and 428 in this lesson. For finer detail, look for a `google.rpc.ErrorInfo` in `details` and use its `reason` and `domain`. "Avoid matching the free-form message text" (from the docs).

The SDK picks a subclass of `RequestError` by HTTP status:

| Status | Class |
| --- | --- |
| 400, 422 | `ValidationError`, with a `violations` list |
| 401 | `AuthenticationError` |
| 403 | `PermissionError` |
| 404 | `NotFoundError` |
| 409 | `ConflictError` |
| 412 | `PreconditionError` |
| 429 | `RateLimitError` |
| 500 and up | `ServerError` |
| anything else | `RequestError` |

Every `RequestError` has `code`, `httpStatus`, `raw` (the parsed body), `decoded` (details by type), `retryAfter` and `requestId`. Failures without a response are `ConnectionError`, `TimeoutError` or `CancellationError`. "Unknown errors remain unknown", and a connection failure doesn't mean a write wasn't accepted (from the docs).

A `ResourceWaitError` has a `kind`: `identity`, `failure`, `interrupted`, `state`, `request` or `canceled`. The delete earlier was `kind: request`, a read that failed with a 404.

### What the SDK retries

"The default is at most two additional attempts for transient failures on safe unary requests. Supported mutations get one idempotency key per call, reused with the same body on retries" (from the README). Here a create meets two 503s:

```js
const s = await client.create({ imageRef: 'python:3.12', resources: 'small' });
console.log('created:', s.name);
```

```text
> POST https://connect.docker.com/sandboxes/v1/sandboxes
>   authorization: Bearer labtoken
>   content-type: application/json
>   idempotency-key: ed9dbc01-dcad-4e37-9309-cd84b4c00348
>   {"imageRef":"python:3.12","resources":{"cpus":2,"memoryMib":"4096"}}
< 503 {"code":"unavailable","message":"try again"}
> POST https://connect.docker.com/sandboxes/v1/sandboxes
…
>   idempotency-key: ed9dbc01-dcad-4e37-9309-cd84b4c00348
…
< 503 {"code":"unavailable","message":"try again"}
> POST https://connect.docker.com/sandboxes/v1/sandboxes
…
>   idempotency-key: ed9dbc01-dcad-4e37-9309-cd84b4c00348
…
< 202 {"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","core":{"status":"creating","createdAt":"2026-09-29T08:00:00Z","etag":"\"1\"","imageRef":"python:3.12","resource…
created: sandboxes/sbx_01lab
```

Three attempts, one key. If the first 503 had really been a lost reply to a create that worked, the service would have answered the second attempt with the first sandbox.

With `maxRetries: 0`, one failure is the end:

```js
await client.create({ imageRef: 'python:3.12', resources: 'small' }, { maxRetries: 0, idempotencyKey: 'job-42-sandbox' });
```

```text
> POST https://connect.docker.com/sandboxes/v1/sandboxes
>   authorization: Bearer labtoken
>   content-type: application/json
>   idempotency-key: job-42-sandbox
>   {"imageRef":"python:3.12","resources":{"cpus":2,"memoryMib":"4096"}}
< 503 {"code":"unavailable","message":"try again"}
ServerError instanceof SandboxesError: true
code: unavailable httpStatus: 503 message: unavailable
```

The key you pass replaces the generated one.

A 429 is waited out. This read met one, with `Retry-After: 1`:

```text
> GET https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab
>   authorization: Bearer labtoken
< 429 {"code":"resourceExhausted","message":"too many requests"}
> GET https://connect.docker.com/sandboxes/v1/sandboxes/sbx_01lab
>   authorization: Bearer labtoken
< 200 {"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","core":{"status":"running","createdAt":"2026-09-29T08:00:00Z","etag":"\"2\"","imageRef":"python:3.12","resources…
got sandboxes/sbx_01lab after 1 s
```

"Retries and waiters use valid server delay guidance exactly when the deadline allows it" (from the README).

### Idempotency keys

A key names one logical request. Repeat the request with the same key and "the service can return its original response" (from the docs). The service keeps results "for at least 24 hours". Keys are accepted on these operations only:

| Operations | `Idempotency-Key` |
| --- | --- |
| Create a sandbox, image, process, port, snapshot, secret, or volume | Optional |
| Restore a snapshot | Optional |
| Start, stop, or delete a sandbox | Optional |
| Update a secret | Optional |
| Update a sandbox | Required |

(from the docs)

The rules:

- **Same key, same request.** "Changing the request under that key causes an error, and using a different key submits another action" (from the docs). The spec's `409` for this is "The Idempotency-Key was already used with a different payload".
- **Keep everything.** "Keep the key and the exact request, including any `If-Match` value, for retries" (from the docs).
- **Replays are old news.** "A replay returns the original response, so read the resource afterward to check its latest state" (from the docs).
- **Not everything is covered.** "Process input, signals, and file writes aren't covered by that key. Check the outcome before repeating those actions" (from the docs).

### Your own retry loop

The SDK's retries live inside one call. A loop in your code makes a new call each time, and a new call means a new generated key. Here's a loop that forgets that. Save it as `retry-wrong.mjs`:

```js
import { client } from './lab.mjs';
for (let attempt = 1; attempt <= 4; attempt++) {
  try {
    const created = await client.create({ imageRef: 'node:22', displayName: 'job-42', resources: 'small' });
    console.log(created.name, created.status);
    break;
  } catch (error) { if (attempt === 4) { console.error('gave up'); process.exitCode = 1; } }
}
await client.close();
```

With the stand-in set to refuse four creates with 503:

```console runnable
$ ./run.sh retry-wrong.mjs -e LAB_UNAVAILABLE=4
sandboxes/sbx_02lab creating
$ jq -r '[.method,.path,.idempotencyKey,.status]|@tsv' requests.jsonl
POST	/v1/sandboxes	eb2dad07-3402-4904-9869-f7694b767ec5	503
POST	/v1/sandboxes	eb2dad07-3402-4904-9869-f7694b767ec5	503
POST	/v1/sandboxes	eb2dad07-3402-4904-9869-f7694b767ec5	503
POST	/v1/sandboxes	0fbaafa9-588d-4134-b0bc-d3f9f567e101	503
POST	/v1/sandboxes	0fbaafa9-588d-4134-b0bc-d3f9f567e101	202
```

- **Two policies stacked.** The first call made three attempts under one key, the SDK's two retries. The loop then made a second call with a new key. Five requests for what you meant as four.
- **Two keys.** If the first key's create had really succeeded behind a lost reply, the second key would have made a second sandbox, billed and counted.

And with the stand-in refusing with 403:

```console runnable
$ ./run.sh retry-wrong.mjs -e LAB_DENIED=1
gave up
$ jq -r '[.method,.path,.idempotencyKey,.status]|@tsv' requests.jsonl
POST	/v1/sandboxes	cb4a1898-026f-46a9-b4f3-6562fb76acbc	403
POST	/v1/sandboxes	eef927bb-ed16-4126-8e0f-f53a523763ac	403
POST	/v1/sandboxes	3f88d96b-28d6-427f-a03f-ee73af7676f4	403
POST	/v1/sandboxes	02dc9611-e441-4e93-a128-8c06fb16df75	403
```

A permission refusal won't change on its own. Retrying it four times only spent requests, and `gave up` hides the reason.

The docs' loop fixes all three: one key for the job, `maxRetries: 0`, and a retry only for `unavailable`:

```typescript
for (let attempt = 0; attempt < attempts; attempt++) {
  try {
    return await client.kits.launch(
      'shell',
      { displayName, resources: { cpus: 2, memoryMib: 4096 } },
      {
        idempotencyKey: requestId,
        timeoutMs: 300_000,
        signal,
        maxRetries: 0,
      },
    );
  } catch (error) {
    if (
      !(error instanceof RequestError) ||
      error.raw.code !== 'unavailable' ||
      attempt + 1 === attempts
    )
      throw error;
  }
}
```

(from the docs)

"Generate the key once, then persist it with the job if retries can happen in another program run" (from the docs). For production, add a delay with jitter between attempts. For `resourceExhausted`, the docs' version of this loop waits for the error's retry delay, and treats a quota refusal as a reason to clean up, not to hammer: "A quota refusal may need cleanup or an account change rather than another immediate request" (from the docs).

## Limits, lists and many sandboxes

### Quotas and rate limits

| Resource | Default limit |
| --- | ---: |
| Concurrent sandboxes | 10 |
| Stored sandboxes | 50 |
| Volumes | 100 |
| Secrets | 100 |
| Images being prepared at the same time | 3 |

(from the docs)

These are per account, "not a separate allowance per user" (from the docs), and your account can have others. Counting what you see doesn't reserve anything: "Treat the create response as the final decision, even when your count appears below a planned limit" (from the docs).

Rate limits are different. Both come back as `resourceExhausted`, and "Check the error details to distinguish a rate limit from a resource quota. Waiting can resolve a rate limit, but exceeding a quota requires reducing resource usage" (from the docs).

### Pages

Lists come a page at a time. The default page size is 25 for sandboxes, images, snapshots, volumes and secrets, and a page can hold up to 100. The SDK's iterators follow the pages for you:

```js
for await (const item of client.allSandboxes({ query: { pageSize: 2 } })) console.log('item:', item.name, item.core.status);
```

```text
> GET https://connect.docker.com/sandboxes/v1/sandboxes?pageSize=2
>   authorization: Bearer labtoken
< 200 {"sandboxes":[{"name":"sandboxes/sbx_01lab","uid":"sbx_01lab","core":{"status":"running","createdAt":"2026-09-29T08:00:00Z","etag":"\"2\"","imageRef":"python:3.…
item: sandboxes/sbx_01lab running
item: sandboxes/sbx_02lab running
> GET https://connect.docker.com/sandboxes/v1/sandboxes?pageSize=2&pageToken=page-2
>   authorization: Bearer labtoken
< 200 {"sandboxes":[{"name":"sandboxes/sbx_03lab","uid":"sbx_03lab","core":{"status":"stopped","createdAt":"2026-09-29T08:00:00Z","etag":"\"2\"","imageRef":"python:3.…
item: sandboxes/sbx_03lab stopped
```

- The first reply had two sandboxes and a `nextPageToken`, `page-2`, which is the stand-in's.
- The SDK sent it back as `pageToken`, with the same `pageSize`, and stopped at the empty token.
- "Continue until `nextPageToken` is empty, even if a page contains fewer items than you requested" (from the docs). Keep the filter, order and page size the same between pages.

`client.all({ pageSize })` is the same walk. `.collect()` gathers everything into an array, in memory; `for await` handles items as they come. `client.list()` returns one page, `{ items, nextPageToken }`, as in the PAT example. "Pagination has no default total timeout; each page request retains its 30-second timeout" (from the README). An explicit `timeoutMs` bounds the whole walk, including the time your loop spends on each item.

Filters are strings the service reads, like `status=completed` for images. "An invalid filter should be fixed, not silently removed and retried as an unfiltered list" (from the docs).

### Work across many sandboxes

To run one command in many sandboxes, bound the concurrency and keep each result:

```typescript
const outcomes: Outcome[] = [];
const size = Number.isFinite(bound) ? Math.max(1, Math.trunc(bound)) : 1;
for (let start = 0; start < sandboxes.length; start += size) {
  const group = sandboxes.slice(start, start + size);
  const settled = await Promise.allSettled(
    group.map((sandbox) =>
      sandbox.processes.run({ args }, { timeoutMs: 300_000 }),
    ),
  );
  settled.forEach((result, index) => {
    outcomes.push(
      result.status === 'fulfilled'
        ? { sandboxName: group[index].name, response: result.value }
        : { sandboxName: group[index].name, failure: result.reason },
    );
  });
}
return outcomes;
```

(from the docs)

- **Groups of `size`** run at once, so you never have more than `bound` requests in flight.
- **`Promise.allSettled`** waits for all of a group, successes and failures, so "one failed request does not discard every other result" (from the docs).
- **Each outcome** keeps the sandbox name with its result or failure. A fulfilled result can still hold a nonzero exit code.

### `withSandbox`: create, use, clean up

`client.withSandbox(input, callback)` creates a sandbox, waits for it, runs your callback, and then tries to delete it, even when the callback fails. What "tries" means matters. This program runs it three ways with the lab stand-in:

```js
import { WorkflowError } from '@docker/sandboxes';
import { client, requests } from './lab.mjs';
const show = (from) => requests.slice(from).map((r) => `  ${r.method} ${r.path}${r.query.force ? '?force=' + r.query.force : ''} -> ${r.status}`).join('\n');
const options = { imageRef: 'node:22', displayName: 'one-shot', resources: 'small' };
const hello = (sandbox) => sandbox.processes.run({ args: ['echo', 'Hello from Docker Sandboxes'] }, { timeoutMs: 60_000 });
const stop = async (sandbox) => (await (await client.get(sandbox.name)).stop()).waitUntilStopped({ pollIntervalMs: 10 });
const report = (e) => console.log(e.constructor.name, '| phase:', e.phase, '| cleanup:', e.cleanup.status, '| cause:', e.cause?.constructor.name, e.cause?.message);

console.log('--- 1. withSandbox around a running sandbox');
let from = requests.length;
try { await client.withSandbox(options, async (sandbox) => (await hello(sandbox)).stdout.trim()); } catch (e) { report(e); }
console.log(show(from));

console.log('--- 2. the cookbook pattern: stop inside the callback');
from = requests.length;
const out = await client.withSandbox(options, async (sandbox) => {
  const result = await hello(sandbox);
  await stop(sandbox);
  return result.stdout.trim();
});
console.log('returned:', out);
console.log(show(from));

console.log('--- 3. the callback fails after stopping');
from = requests.length;
try { await client.withSandbox(options, async (sandbox) => { await stop(sandbox); throw new Error('the job failed'); }); } catch (e) { report(e); }
console.log(show(from));
await client.close();
```

```console runnable
$ ./run.sh scoped.mjs
--- 1. withSandbox around a running sandbox
WorkflowError | phase: cleanup | cleanup: failed | cause: ConflictError failedPrecondition
  POST /v1/sandboxes -> 202
  GET /v1/sandboxes/sbx_02lab -> 200
  POST /v1/sandboxes/sbx_02lab/endpoint-credentials -> 200
  POST /v1/processes -> 201
  GET /v1/processes/p_01lab/output -> 200
  GET /v1/sandboxes/sbx_02lab -> 200
  DELETE /v1/sandboxes/sbx_02lab -> 409
--- 2. the cookbook pattern: stop inside the callback
returned: Hello from Docker Sandboxes
  POST /v1/sandboxes -> 202
  GET /v1/sandboxes/sbx_03lab -> 200
  POST /v1/sandboxes/sbx_03lab/endpoint-credentials -> 200
  POST /v1/processes -> 201
  GET /v1/processes/p_02lab/output -> 200
  GET /v1/sandboxes/sbx_03lab -> 200
  POST /v1/sandboxes/sbx_03lab/stop -> 202
  GET /v1/sandboxes/sbx_03lab -> 200
  GET /v1/sandboxes/sbx_03lab -> 200
  DELETE /v1/sandboxes/sbx_03lab -> 204
--- 3. the callback fails after stopping
WorkflowError | phase: callback | cleanup: deleted | cause: Error the job failed
  POST /v1/sandboxes -> 202
  GET /v1/sandboxes/sbx_04lab -> 200
  GET /v1/sandboxes/sbx_04lab -> 200
  POST /v1/sandboxes/sbx_04lab/stop -> 202
  GET /v1/sandboxes/sbx_04lab -> 200
  GET /v1/sandboxes/sbx_04lab -> 200
  DELETE /v1/sandboxes/sbx_04lab -> 204
```

1. **Cleanup reads the sandbox and deletes it without `force`.** No `?force=true` appears on the `DELETE`. The lab stand-in, like the rule in the docs, refuses to delete a running sandbox without it, so the delete got 409. `withSandbox` threw a `WorkflowError` with `phase: cleanup` and `cleanup.status: failed`. The sandbox is still there, running. A real service may accept or refuse it; either way, your code has to handle both.
2. **The docs' pattern stops the sandbox inside the callback**, waits for `stopped`, and returns. Cleanup's delete then found a stopped sandbox and got 204. The callback's value came back.
3. **A failing callback** still gets cleanup. The `WorkflowError` says `phase: callback`, `cleanup: deleted`, and its `cause` is your error.

A `WorkflowError` has `phase` (`create`, `ready`, `callback` or `cleanup`), `resource`, `cleanup` with a `status` of `notAttempted`, `deleted` or `failed`, and a `cause`. "Cleanup has its own deadline" (from the docs), which you can set with a third argument, `{ cleanup: { timeoutMs } }`. "Do not treat a client timeout as confirmation that the sandbox was deleted" (from the docs).

The docs' full version also checks that the sandbox it's stopping is the same one: `if (current.uid !== sandbox.uid) throw new Error('Sandbox identity changed; refusing to stop a replacement')`, and reports both errors with `AggregateError` when the command and the stop both fail.

### Closing the client

"`close()` cancels client-owned work and clears its in-memory credentials. It does not delete sandboxes or revoke remote credentials" (from the README). Close it in `finally`, and delete what you created on purpose.

## The REST API without the SDK

Everything the SDK did in this lesson is a REST call you can make yourself:

- **Base URLs**: management routes go to `https://connect.docker.com/sandboxes`; process and file routes go to the sandbox's `core.endpoint.uri`. "Append the `/v1` route to the base URL, preserving any existing path" (from the docs), so `/v1/sandboxes` becomes `https://connect.docker.com/sandboxes/v1/sandboxes`. "A sandbox's endpoint can change when its runtime changes. Read the sandbox resource again before reconnecting to get its endpoint" (from the docs).
- **Auth**: `Authorization: Bearer <access token>` from the PAT exchange; for a sandbox's endpoint, the token from `POST /v1/sandboxes/{sandbox}/endpoint-credentials`.
- **Changes**: `If-Match` with the quoted etag, and `Idempotency-Key` where the table above allows it.
- **Numbers**: the spec types 64-bit fields (`format: int64`) as an integer or a string. The SDK sends strings, like `"memoryMib":"4096"`, and the stand-in's replies used them too, like `"size":"6"`. A `Duration` is a string matching `^-?\d+(\.\d{1,9})?s$` (from the spec), like `"7200s"`.
- **Owner**: "leave the optional `parent` field empty in requests" (from the docs). The token decides the account.

The spec has 58 operations:

| Area | Operations |
| --- | --- |
| Sandboxes | `GET` and `POST /v1/sandboxes`; `GET`, `PATCH` and `DELETE /v1/sandboxes/{sandbox}`; `POST …/start`, `…/stop`, `…/renew-timeout`, `…/snapshots`, `…/ssh-certificates`, `…/endpoint-credentials` |
| Ports | `GET` and `POST /v1/sandboxes/{sandbox}/ports`; `GET` and `DELETE …/ports/{port}` |
| Policy | `GET /v1/network-policies` and `GET /v1/policy-logs` for the account; the same two under `/v1/sandboxes/{sandbox}/` |
| MCP | `GET /v1/sandboxes/{sandbox}/mcp-gateway`, `POST …/mcp-gateway/servers`; `GET /v1/mcp-servers/{mcpServer}/authorization`, `POST …/authorization/authorize` |
| Secrets, volumes | `GET` and `POST /v1/secrets`, `GET`, `PUT` and `DELETE /v1/secrets/{secret}`; `GET` and `POST /v1/volumes`, `GET` and `DELETE /v1/volumes/{volume}` |
| Snapshots | `GET /v1/snapshots`; `GET` and `DELETE /v1/snapshots/{snapshot}`; `POST …/restore` |
| Images | `GET` and `POST /v1/images`; `GET` and `DELETE /v1/images/{image}`; `GET …/pull-spec` |
| Identity | `POST /v1/identity/exchange` |
| Processes, on the sandbox endpoint | `GET` and `POST /v1/processes`, `POST /v1/processes/exec`, `GET /v1/processes/{process}`, `…/output`, `…/interact` (a WebSocket), `POST …/signal` |
| Files, on the sandbox endpoint | `GET` and `DELETE /v1/files`, `GET` and `PUT /v1/files/content`, `PUT /v1/files/directories`, `GET /v1/files/download`, `POST /v1/files/move`, `GET /v1/files/stat`, `POST /v1/files/upload` |

The SDK has a lower level too: "`client.api` exposes explicit request envelopes. For a conditional read, pass `If-None-Match`; a `304` response becomes `undefined`. `client.api.raw` retains HTTP status and response headers" (from the README).

```quiz
id: api-retry-key
question: "A job retries `client.create(input)` in its own loop, up to 3 times, when it catches an error. The service is slow and returns 503 twice before accepting. How many sandboxes can this create, at worst?"
options:
  - text: "More than one: each call generates its own idempotency key, so a create that succeeded behind a lost reply isn't recognized by the next call"
    correct: true
  - text: "Exactly one, because the SDK reuses one key"
    why: "Only within a call. A new `client.create()` call is a new logical request with a new key, unless you pass `idempotencyKey` yourself."
  - text: "None: 503 means nothing happened"
    why: "A 503 you received means that attempt was refused. A lost response or a timeout doesn't tell you whether the create was accepted."
  - text: "Exactly one, because display names are unique"
    why: "`displayName` is a label. Nothing in the spec makes it unique; `name` is the identity."
explain: "Pass one `idempotencyKey` for the job on every attempt, set `maxRetries: 0` if your loop is the retry policy, and retry only codes that can succeed later, like `unavailable`."
```

```quiz
id: api-withsandbox
question: "`withSandbox` ran your callback, which returned normally with the sandbox still running. Cleanup's delete was refused and it threw a `WorkflowError`. What's true?"
options:
  - text: "Its `phase` is `cleanup`, `cleanup.status` is `failed`, and the sandbox may still exist; find it by `e.resource` and clean it up"
    correct: true
  - text: "The sandbox is gone, because `withSandbox` always forces deletion"
    why: "Its cleanup deletes without `force`, as the capture shows: no `?force=true` on the `DELETE`."
  - text: "The callback's work is lost, because the error replaced its result"
    why: "The work inside the sandbox happened. What failed is the cleanup after it."
  - text: "Its `phase` is `callback`"
    why: "The callback succeeded. `phase` says which step failed."
explain: "Stop the sandbox inside the callback and wait for `stopped`, as the docs' recipe does, so cleanup can delete it. And treat `cleanup.status` as the source of truth: only `deleted` means it's gone."
```

## Practice

```checklist
id: sandboxes-api-checklist
title: Before you ship code that uses the Sandboxes API
intro: Go through this list before your program creates cloud sandboxes on its own.
items:
  - id: auth
    text: "Automation signs in with `pat()` and a PAT that has `sandbox:use`, kept in a secret store, never in a sandbox, source or logs."
  - id: env
    text: "`SANDBOXES_API_URL`, `DOCKER_OAUTH_ISSUER`, `DOCKER_TOKEN_EXCHANGE_URL` and `DOCKER_GOVERNANCE_URL` are unset where the program runs."
  - id: size
    text: "Every create names a size or a supported CPU and memory pair, and every sandbox has a `lifecycle` timeout with an `onTimeout` you chose on purpose."
  - id: wait
    text: "The program waits with `waitUntilRunning()` before using a sandbox, and checks for kit setup it depends on, with a delay and a deadline."
  - id: exit
    text: "Commands are argument vectors, `sh -c` only for shell syntax, every `processes.run()` has `timeoutMs`, and every result's `exitCode` is checked."
  - id: keys
    text: "Creates and other mutations that can be retried carry an idempotency key saved with the job, and your own retry loops set `maxRetries: 0`."
  - id: errors
    text: "Errors are handled by class and `code`, not message text, and only `unavailable` and rate limits are retried."
  - id: etags
    text: "The program uses the handle each call returns, calls `refresh()` before deleting, and treats only a 204 or a finished `waitUntilDeleted()` as deleted."
  - id: secrets
    text: "Provider keys are stored secrets attached by resource name, not environment values or command arguments."
  - id: cleanup
    text: "Every created sandbox, volume, snapshot, image, port and policy has a place in the program that deletes it, and `close()` is in a `finally`."
```

The three tasks use the lab from the start of the lesson in `~/lab/sdkapp`: the SDK, `lab.mjs` and `run.sh`. Each task's setup puts them back if they're missing. Every check runs your program with `./run.sh` and reads `requests.jsonl`.

```task
id: sdk-launch
title: A nightly test sandbox from a kit
goal: |
  Write `~/lab/sdkapp/launch.mjs`. It imports `client` from `./lab.mjs` and launches the bundled `shell` kit with:

  1. the display name `nightly-tests`
  2. the `medium` size
  3. the environment variable `RUN` set to `nightly`
  4. a two-hour lifetime, after which the sandbox is stopped, not deleted
  5. the stored secret `secrets/sec_01lab` attached
  6. the idempotency key `nightly-2026-09-29`

  Then it waits until the sandbox is running and prints the running sandbox's name and status, separated by a space.

  Run it with `./run.sh launch.mjs` from `~/lab/sdkapp`, and read what it sent with `jq . requests.jsonl`.
hints:
  - "`client.kits.launch(name, input, options)`: the idempotency key goes in the third argument."
  - "The lifetime is `lifecycle: { timeoutMs, onTimeout }`, in milliseconds. Two hours is `2 * 60 * 60 * 1000`."
  - "Secrets go in `storage: { secrets: [...] }`, by resource name."
  - "`launch()` returns a handle in `creating`. `waitUntilRunning()` returns a new one."
setup: |
  mkdir -p /home/learner/lab/sdkapp
  cd /home/learner/lab/sdkapp
  [ -f node_modules/@docker/sandboxes/package.json ] || {
    printf '{"type":"module","private":true}\n' > package.json
    docker run --rm -v /home/learner/lab/sdkapp:/app -w /app node:22-slim npm install --no-audit --no-fund --loglevel=error @docker/sandboxes@0.51.0
  }
  cat > run.sh <<'SH'
  #!/bin/sh
  # ./run.sh FILE [docker run options]: run FILE with Node 22, offline.
  f=$1; shift
  exec docker run --rm --network none "$@" -v /home/learner/lab/sdkapp:/app -w /app node:22-slim node "$f"
  SH
  chmod +x run.sh
  cat > lab.mjs <<'JS'
  // A stand-in for Docker Cloud Sandboxes. It answers every request the SDK
  // sends, inside this container, and appends each one to requests.jsonl.
  import { appendFileSync, writeFileSync } from 'node:fs';
  import { Sandboxes } from '@docker/sandboxes';

  export const requests = [];
  const log = new URL('./requests.jsonl', import.meta.url);
  writeFileSync(log, '');

  // LAB_UNAVAILABLE=n: the next n creates get 503. LAB_DENIED=1: creates get 403.
  let unavailable = Number(process.env.LAB_UNAVAILABLE ?? 0);
  let lastId = 1;
  let lastProcess = 0;
  const boxes = new Map([['sbx_01lab', { status: 'running', version: 3, displayName: 'ci-runner', imageRef: 'node:22', resources: { cpus: 2, memoryMib: '4096' } }]]);
  const host = (uid) => `${uid.replace('_', '-')}.sandboxes.example`;
  const view = (uid) => {
    const b = boxes.get(uid);
    return { name: `sandboxes/${uid}`, uid, displayName: b.displayName, core: {
      status: b.status, createdAt: '2026-09-29T08:00:00Z', etag: `"${b.version}"`, imageRef: b.imageRef, resources: b.resources,
      endpoint: { uri: `https://${host(uid)}/api`, protocol: 'http', credentialAudience: host(uid), sandbox: `sandboxes/${uid}`, sandboxUid: uid, apiVersion: 'v1',
        capabilities: ['createProcess', 'exec', 'getProcess', 'listProcesses', 'readOutput', 'list', 'readFile', 'writeFile', 'stat', 'mkdir', 'remove', 'upload', 'download'],
        authentication: { scheme: 'scopedBearer', defaultTtl: '300s', maxTtl: '300s' } } } };
  };
  const settles = { creating: 'running', starting: 'running', stopping: 'stopped' };
  const refuse = (status, code, message) => [status, { code, message: `lab stand-in: ${message}` }];
  const chunk = (stream, text) => ({ stream, data: Buffer.from(text).toString('base64'), streamSequence: '1' });
  const run = (cmd) => {
    const argv = JSON.stringify(cmd);
    if (argv === '["npm","test"]' || argv === '["sh","-c","npm test"]') return [chunk('stdout', 'tests 42, pass 41, fail 1\n'), 1];
    if (cmd[0] === 'echo') return [chunk('stdout', cmd.slice(1).join(' ') + '\n'), 0];
    if (cmd[0] === 'printenv') return [chunk('stdout', 'nightly\n'), 0];
    return [chunk('stderr', `no program named ${JSON.stringify(cmd[0])}\n`), 127];
  };

  function answer(method, path, url, headers, body) {
    if (path === '/v1/sandboxes' && method === 'POST') {
      if (process.env.LAB_DENIED === '1') return refuse(403, 'permissionDenied', 'this account has no Cloud Sandboxes access');
      if (unavailable > 0) { unavailable -= 1; return refuse(503, 'unavailable', 'no capacity right now'); }
      const uid = `sbx_0${++lastId}lab`;
      boxes.set(uid, { status: 'creating', version: 1, displayName: body.displayName, imageRef: body.imageRef ?? 'docker/sandbox-templates:shell-docker', resources: body.resources });
      return [202, view(uid)];
    }
    const [, uid, action] = path.match(/^\/v1\/sandboxes\/([^/]+)\/?(.*)$/) ?? [];
    const b = boxes.get(uid);
    if (uid && !b) return method === 'DELETE' ? [204] : refuse(404, 'notFound', 'no such sandbox');
    if (uid && action === '' && method === 'GET') {
      if (b.status === 'deleting') { boxes.delete(uid); return refuse(404, 'notFound', 'no such sandbox'); }
      if (settles[b.status]) { b.status = settles[b.status]; b.version += 1; }
      return [200, view(uid)];
    }
    if (uid && action === 'endpoint-credentials') return [200, { token: 'endpoint-labtoken', expireTime: new Date(Date.now() + 600_000).toISOString(), permissions: body.permissions, sandbox: `sandboxes/${uid}`, audience: host(uid) }];
    if (uid && (action === 'stop' || action === 'start' || (action === '' && method === 'DELETE'))) {
      if (!headers.get('if-match')) return refuse(428, 'failedPrecondition', 'If-Match is required');
      if (headers.get('if-match') !== `"${b.version}"`) return refuse(412, 'failedPrecondition', 'etag mismatch');
      if (action === 'stop' && b.status !== 'running') return refuse(409, 'failedPrecondition', `the sandbox is ${b.status}`);
      if (action === 'start' && b.status !== 'stopped') return refuse(409, 'failedPrecondition', `the sandbox is ${b.status}`);
      if (method === 'DELETE' && b.status === 'running' && url.searchParams.get('force') !== 'true') return refuse(409, 'failedPrecondition', 'the sandbox is running; set force to delete it');
      if (method === 'DELETE' && b.status === 'stopped') { boxes.delete(uid); return [204]; }
      b.status = { stop: 'stopping', start: 'starting', '': 'deleting' }[action]; b.version += 1;
      return [202, view(uid)];
    }
    if (path === '/v1/processes' && method === 'POST') {
      lastProcess += 1;
      return [201, { name: `processes/p_0${lastProcess}lab`, uid: `p_0${lastProcess}lab`, pid: 40 + lastProcess, state: 'running', lastStreamSequence: '0', receiptKind: 'fresh', label: `p_0${lastProcess}lab` }];
    }
    if (/^\/v1\/processes\/[^/]+\/output$/.test(path)) {
      const [out, exitCode] = run(requests.findLast((r) => r.path === '/v1/processes').body.cmd);
      return [200, { chunks: [out], nextResumeFrom: '1', exited: { exitCode } }];
    }
    return refuse(404, 'notFound', 'this route is not in the stand-in');
  }

  async function fetch(input, init) {
    const req = input instanceof Request ? input : new Request(input, init);
    const url = new URL(req.url);
    const path = url.pathname.replace(/^\/(sandboxes|api)/, '');
    const text = req.body ? await req.text() : '';
    const body = req.headers.get('content-type')?.includes('json') && text ? JSON.parse(text) : undefined;
    const [status, reply] = answer(req.method, path, url, req.headers, body);
    const record = { method: req.method, host: url.hostname, path, query: Object.fromEntries(url.searchParams),
      idempotencyKey: req.headers.get('idempotency-key') ?? undefined, ifMatch: req.headers.get('if-match') ?? undefined, body: structuredClone(body), status };
    for (const kit of record.body?.kits ?? []) kit.artifact.inline = `<${kit.artifact.inline.length} characters of base64>`;
    requests.push(record);
    appendFileSync(log, JSON.stringify(record) + '\n');
    return new Response(status === 204 ? null : JSON.stringify(reply), { status, headers: { 'content-type': 'application/json' } });
  }

  export const client = new Sandboxes({ accessToken: 'labtoken', transportRetries: 'none', fetch,
    endpointClientFactory: () => ({ fetch, transportRetries: 'none' }) });
  JS
  rm -f launch.mjs requests.jsonl
checks:
  - name: "`launch.mjs` prints `sandboxes/sbx_02lab running`"
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh launch.mjs 2>&1 | tail -1
    expect: sandboxes/sbx_02lab running
  - name: It launches the bundled `shell` kit
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh launch.mjs >/dev/null 2>&1; jq -r 'select(.method == "POST" and .path == "/v1/sandboxes") | .body.kits[0].artifact.ref.ref' requests.jsonl
    expect: shell
  - name: It's medium, 4 CPUs and 8192 MiB
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh launch.mjs >/dev/null 2>&1; jq -r 'select(.method == "POST" and .path == "/v1/sandboxes") | .body.resources | "\(.cpus) \(.memoryMib)"' requests.jsonl
    expect: 4 8192
  - name: It stops after two hours
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh launch.mjs >/dev/null 2>&1; jq -r 'select(.method == "POST" and .path == "/v1/sandboxes") | .body.features.timeouts | "\(.timeout) \(.onTimeout)"' requests.jsonl
    expect: 7200s stop
  - name: The secret is attached and `RUN` is `nightly`
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh launch.mjs >/dev/null 2>&1; jq -r 'select(.method == "POST" and .path == "/v1/sandboxes") | "\(.body.features.storedSecrets.secrets | join(",")) \(.body.environment.RUN)"' requests.jsonl
    expect: secrets/sec_01lab nightly
  - name: It's `nightly-tests`, created under the key `nightly-2026-09-29`
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh launch.mjs >/dev/null 2>&1; jq -r 'select(.method == "POST" and .path == "/v1/sandboxes") | "\(.body.displayName) \(.idempotencyKey)"' requests.jsonl
    expect: nightly-tests nightly-2026-09-29
solution: |
  cd /home/learner/lab/sdkapp
  cat > launch.mjs <<'JS'
  import { client } from './lab.mjs';

  const sandbox = await client.kits.launch('shell', {
    displayName: 'nightly-tests',
    resources: 'medium',
    environment: { RUN: 'nightly' },
    lifecycle: { timeoutMs: 2 * 60 * 60 * 1000, onTimeout: 'stop' },
    storage: { secrets: ['secrets/sec_01lab'] },
  }, { idempotencyKey: 'nightly-2026-09-29' });
  const running = await sandbox.waitUntilRunning({ pollIntervalMs: 10 });
  console.log(running.name, running.status);
  await client.close();
  JS
```

```task
id: sdk-job
title: A test job that reports honestly
goal: |
  `~/lab/sdkapp/job.mjs` runs a project's tests in the existing sandbox `sandboxes/sbx_01lab`. It says `tests passed` whatever happens, and then it tries to delete the sandbox, which the team wants to keep. Run it with `./run.sh job.mjs` and read `requests.jsonl` to see why.

  Fix it so that it:

  1. runs `npm test` properly, with a five-minute limit on the whole run
  2. prints the command's standard output (and its standard error to standard error)
  3. stops the sandbox instead of deleting it, with the idempotency key `job-42-stop`, waits until it's stopped, and prints the stopped sandbox's name and status
  4. exits with the command's exit code
hints:
  - "`args` is an argument vector: each item is one argument."
  - "`result.stdout`, `result.stderr` and `result.exitCode` are on the result of `processes.run()`."
  - "`sandbox.stop({ idempotencyKey })` returns a new handle. Wait on that one."
  - "Set `process.exitCode` instead of calling `process.exit()`, so the program still stops the sandbox and closes the client."
setup: |
  mkdir -p /home/learner/lab/sdkapp
  cd /home/learner/lab/sdkapp
  [ -f node_modules/@docker/sandboxes/package.json ] || {
    printf '{"type":"module","private":true}\n' > package.json
    docker run --rm -v /home/learner/lab/sdkapp:/app -w /app node:22-slim npm install --no-audit --no-fund --loglevel=error @docker/sandboxes@0.51.0
  }
  cat > run.sh <<'SH'
  #!/bin/sh
  # ./run.sh FILE [docker run options]: run FILE with Node 22, offline.
  f=$1; shift
  exec docker run --rm --network none "$@" -v /home/learner/lab/sdkapp:/app -w /app node:22-slim node "$f"
  SH
  chmod +x run.sh
  cat > lab.mjs <<'JS'
  // A stand-in for Docker Cloud Sandboxes. It answers every request the SDK
  // sends, inside this container, and appends each one to requests.jsonl.
  import { appendFileSync, writeFileSync } from 'node:fs';
  import { Sandboxes } from '@docker/sandboxes';

  export const requests = [];
  const log = new URL('./requests.jsonl', import.meta.url);
  writeFileSync(log, '');

  // LAB_UNAVAILABLE=n: the next n creates get 503. LAB_DENIED=1: creates get 403.
  let unavailable = Number(process.env.LAB_UNAVAILABLE ?? 0);
  let lastId = 1;
  let lastProcess = 0;
  const boxes = new Map([['sbx_01lab', { status: 'running', version: 3, displayName: 'ci-runner', imageRef: 'node:22', resources: { cpus: 2, memoryMib: '4096' } }]]);
  const host = (uid) => `${uid.replace('_', '-')}.sandboxes.example`;
  const view = (uid) => {
    const b = boxes.get(uid);
    return { name: `sandboxes/${uid}`, uid, displayName: b.displayName, core: {
      status: b.status, createdAt: '2026-09-29T08:00:00Z', etag: `"${b.version}"`, imageRef: b.imageRef, resources: b.resources,
      endpoint: { uri: `https://${host(uid)}/api`, protocol: 'http', credentialAudience: host(uid), sandbox: `sandboxes/${uid}`, sandboxUid: uid, apiVersion: 'v1',
        capabilities: ['createProcess', 'exec', 'getProcess', 'listProcesses', 'readOutput', 'list', 'readFile', 'writeFile', 'stat', 'mkdir', 'remove', 'upload', 'download'],
        authentication: { scheme: 'scopedBearer', defaultTtl: '300s', maxTtl: '300s' } } } };
  };
  const settles = { creating: 'running', starting: 'running', stopping: 'stopped' };
  const refuse = (status, code, message) => [status, { code, message: `lab stand-in: ${message}` }];
  const chunk = (stream, text) => ({ stream, data: Buffer.from(text).toString('base64'), streamSequence: '1' });
  const run = (cmd) => {
    const argv = JSON.stringify(cmd);
    if (argv === '["npm","test"]' || argv === '["sh","-c","npm test"]') return [chunk('stdout', 'tests 42, pass 41, fail 1\n'), 1];
    if (cmd[0] === 'echo') return [chunk('stdout', cmd.slice(1).join(' ') + '\n'), 0];
    if (cmd[0] === 'printenv') return [chunk('stdout', 'nightly\n'), 0];
    return [chunk('stderr', `no program named ${JSON.stringify(cmd[0])}\n`), 127];
  };

  function answer(method, path, url, headers, body) {
    if (path === '/v1/sandboxes' && method === 'POST') {
      if (process.env.LAB_DENIED === '1') return refuse(403, 'permissionDenied', 'this account has no Cloud Sandboxes access');
      if (unavailable > 0) { unavailable -= 1; return refuse(503, 'unavailable', 'no capacity right now'); }
      const uid = `sbx_0${++lastId}lab`;
      boxes.set(uid, { status: 'creating', version: 1, displayName: body.displayName, imageRef: body.imageRef ?? 'docker/sandbox-templates:shell-docker', resources: body.resources });
      return [202, view(uid)];
    }
    const [, uid, action] = path.match(/^\/v1\/sandboxes\/([^/]+)\/?(.*)$/) ?? [];
    const b = boxes.get(uid);
    if (uid && !b) return method === 'DELETE' ? [204] : refuse(404, 'notFound', 'no such sandbox');
    if (uid && action === '' && method === 'GET') {
      if (b.status === 'deleting') { boxes.delete(uid); return refuse(404, 'notFound', 'no such sandbox'); }
      if (settles[b.status]) { b.status = settles[b.status]; b.version += 1; }
      return [200, view(uid)];
    }
    if (uid && action === 'endpoint-credentials') return [200, { token: 'endpoint-labtoken', expireTime: new Date(Date.now() + 600_000).toISOString(), permissions: body.permissions, sandbox: `sandboxes/${uid}`, audience: host(uid) }];
    if (uid && (action === 'stop' || action === 'start' || (action === '' && method === 'DELETE'))) {
      if (!headers.get('if-match')) return refuse(428, 'failedPrecondition', 'If-Match is required');
      if (headers.get('if-match') !== `"${b.version}"`) return refuse(412, 'failedPrecondition', 'etag mismatch');
      if (action === 'stop' && b.status !== 'running') return refuse(409, 'failedPrecondition', `the sandbox is ${b.status}`);
      if (action === 'start' && b.status !== 'stopped') return refuse(409, 'failedPrecondition', `the sandbox is ${b.status}`);
      if (method === 'DELETE' && b.status === 'running' && url.searchParams.get('force') !== 'true') return refuse(409, 'failedPrecondition', 'the sandbox is running; set force to delete it');
      if (method === 'DELETE' && b.status === 'stopped') { boxes.delete(uid); return [204]; }
      b.status = { stop: 'stopping', start: 'starting', '': 'deleting' }[action]; b.version += 1;
      return [202, view(uid)];
    }
    if (path === '/v1/processes' && method === 'POST') {
      lastProcess += 1;
      return [201, { name: `processes/p_0${lastProcess}lab`, uid: `p_0${lastProcess}lab`, pid: 40 + lastProcess, state: 'running', lastStreamSequence: '0', receiptKind: 'fresh', label: `p_0${lastProcess}lab` }];
    }
    if (/^\/v1\/processes\/[^/]+\/output$/.test(path)) {
      const [out, exitCode] = run(requests.findLast((r) => r.path === '/v1/processes').body.cmd);
      return [200, { chunks: [out], nextResumeFrom: '1', exited: { exitCode } }];
    }
    return refuse(404, 'notFound', 'this route is not in the stand-in');
  }

  async function fetch(input, init) {
    const req = input instanceof Request ? input : new Request(input, init);
    const url = new URL(req.url);
    const path = url.pathname.replace(/^\/(sandboxes|api)/, '');
    const text = req.body ? await req.text() : '';
    const body = req.headers.get('content-type')?.includes('json') && text ? JSON.parse(text) : undefined;
    const [status, reply] = answer(req.method, path, url, req.headers, body);
    const record = { method: req.method, host: url.hostname, path, query: Object.fromEntries(url.searchParams),
      idempotencyKey: req.headers.get('idempotency-key') ?? undefined, ifMatch: req.headers.get('if-match') ?? undefined, body: structuredClone(body), status };
    for (const kit of record.body?.kits ?? []) kit.artifact.inline = `<${kit.artifact.inline.length} characters of base64>`;
    requests.push(record);
    appendFileSync(log, JSON.stringify(record) + '\n');
    return new Response(status === 204 ? null : JSON.stringify(reply), { status, headers: { 'content-type': 'application/json' } });
  }

  export const client = new Sandboxes({ accessToken: 'labtoken', transportRetries: 'none', fetch,
    endpointClientFactory: () => ({ fetch, transportRetries: 'none' }) });
  JS
  rm -f requests.jsonl
  cat > job.mjs <<'JS'
  import { client } from './lab.mjs';

  const sandbox = await client.get('sandboxes/sbx_01lab');
  const result = await sandbox.processes.run({ args: ['npm test'] });
  console.log('tests passed');
  await sandbox.delete();
  await client.close();
  JS
checks:
  - name: "It runs `npm test` as a program and its argument"
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh job.mjs >/dev/null 2>&1; jq -c 'select(.path == "/v1/processes") | .body.cmd' requests.jsonl
    match: '\["npm","test"\]|\["sh","-c","npm test"\]'
  - name: It prints the test output and exits with its exit code
    run: |
      cd /home/learner/lab/sdkapp && { ./run.sh job.mjs 2>/dev/null; echo "exit $?"; } | awk 'NR == 1 { first = $0 } { last = $0 } END { print first " / " last }'
    expect: tests 42, pass 41, fail 1 / exit 1
  - name: It stops the sandbox with the key `job-42-stop` and never deletes it
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh job.mjs >/dev/null 2>&1; jq -r 'select(.method == "DELETE" or (.path | test("/(stop|start)$"))) | "\(.method) \(.path) \(.idempotencyKey)"' requests.jsonl
    expect: POST /v1/sandboxes/sbx_01lab/stop job-42-stop
  - name: It waits until the sandbox is stopped
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh job.mjs 2>/dev/null | tail -1
    expect: sandboxes/sbx_01lab stopped
solution: |
  cd /home/learner/lab/sdkapp
  cat > job.mjs <<'JS'
  import { client } from './lab.mjs';

  const sandbox = await client.get('sandboxes/sbx_01lab');
  const result = await sandbox.processes.run({ args: ['npm', 'test'] }, { timeoutMs: 300_000 });
  process.stdout.write(result.stdout);
  process.stderr.write(result.stderr);
  const stopped = await (await sandbox.stop({ idempotencyKey: 'job-42-stop' })).waitUntilStopped({ pollIntervalMs: 10 });
  console.log(stopped.name, stopped.status);
  process.exitCode = result.exitCode;
  await client.close();
  JS
```

```task
id: sdk-retry
title: A create that survives a busy service
goal: |
  Write `~/lab/sdkapp/retry.mjs`. It imports `client` from `./lab.mjs` and creates the sandbox for job 42 with `client.create()`: image `node:22`, display name `job-42`, size `small`.

  The service is sometimes busy. Make the program retry without ever creating two sandboxes:

  1. Every attempt uses the idempotency key `job-42-create`, and the SDK's own retries are off.
  2. It retries only when the error's code is `unavailable`, and makes at most 4 attempts in all.
  3. On success it prints the sandbox's name and status. When it gives up, it prints why to standard error and exits with status 1.

  The stand-in reads two environment variables: `LAB_UNAVAILABLE=n` answers the next `n` creates with 503 `unavailable`, and `LAB_DENIED=1` answers every create with 403 `permissionDenied`. Try `./run.sh retry.mjs -e LAB_UNAVAILABLE=2`, `-e LAB_UNAVAILABLE=9` and `-e LAB_DENIED=1`, and compare with `retry-wrong.mjs` from the lesson.
hints:
  - "The key and `maxRetries: 0` go in the second argument of `client.create()`."
  - "`import { RequestError } from '@docker/sandboxes'`: the API's code is `error.raw.code`."
  - "Count attempts from 1, and stop when the error isn't `unavailable` or the count reaches 4."
setup: |
  mkdir -p /home/learner/lab/sdkapp
  cd /home/learner/lab/sdkapp
  [ -f node_modules/@docker/sandboxes/package.json ] || {
    printf '{"type":"module","private":true}\n' > package.json
    docker run --rm -v /home/learner/lab/sdkapp:/app -w /app node:22-slim npm install --no-audit --no-fund --loglevel=error @docker/sandboxes@0.51.0
  }
  cat > run.sh <<'SH'
  #!/bin/sh
  # ./run.sh FILE [docker run options]: run FILE with Node 22, offline.
  f=$1; shift
  exec docker run --rm --network none "$@" -v /home/learner/lab/sdkapp:/app -w /app node:22-slim node "$f"
  SH
  chmod +x run.sh
  cat > lab.mjs <<'JS'
  // A stand-in for Docker Cloud Sandboxes. It answers every request the SDK
  // sends, inside this container, and appends each one to requests.jsonl.
  import { appendFileSync, writeFileSync } from 'node:fs';
  import { Sandboxes } from '@docker/sandboxes';

  export const requests = [];
  const log = new URL('./requests.jsonl', import.meta.url);
  writeFileSync(log, '');

  // LAB_UNAVAILABLE=n: the next n creates get 503. LAB_DENIED=1: creates get 403.
  let unavailable = Number(process.env.LAB_UNAVAILABLE ?? 0);
  let lastId = 1;
  let lastProcess = 0;
  const boxes = new Map([['sbx_01lab', { status: 'running', version: 3, displayName: 'ci-runner', imageRef: 'node:22', resources: { cpus: 2, memoryMib: '4096' } }]]);
  const host = (uid) => `${uid.replace('_', '-')}.sandboxes.example`;
  const view = (uid) => {
    const b = boxes.get(uid);
    return { name: `sandboxes/${uid}`, uid, displayName: b.displayName, core: {
      status: b.status, createdAt: '2026-09-29T08:00:00Z', etag: `"${b.version}"`, imageRef: b.imageRef, resources: b.resources,
      endpoint: { uri: `https://${host(uid)}/api`, protocol: 'http', credentialAudience: host(uid), sandbox: `sandboxes/${uid}`, sandboxUid: uid, apiVersion: 'v1',
        capabilities: ['createProcess', 'exec', 'getProcess', 'listProcesses', 'readOutput', 'list', 'readFile', 'writeFile', 'stat', 'mkdir', 'remove', 'upload', 'download'],
        authentication: { scheme: 'scopedBearer', defaultTtl: '300s', maxTtl: '300s' } } } };
  };
  const settles = { creating: 'running', starting: 'running', stopping: 'stopped' };
  const refuse = (status, code, message) => [status, { code, message: `lab stand-in: ${message}` }];
  const chunk = (stream, text) => ({ stream, data: Buffer.from(text).toString('base64'), streamSequence: '1' });
  const run = (cmd) => {
    const argv = JSON.stringify(cmd);
    if (argv === '["npm","test"]' || argv === '["sh","-c","npm test"]') return [chunk('stdout', 'tests 42, pass 41, fail 1\n'), 1];
    if (cmd[0] === 'echo') return [chunk('stdout', cmd.slice(1).join(' ') + '\n'), 0];
    if (cmd[0] === 'printenv') return [chunk('stdout', 'nightly\n'), 0];
    return [chunk('stderr', `no program named ${JSON.stringify(cmd[0])}\n`), 127];
  };

  function answer(method, path, url, headers, body) {
    if (path === '/v1/sandboxes' && method === 'POST') {
      if (process.env.LAB_DENIED === '1') return refuse(403, 'permissionDenied', 'this account has no Cloud Sandboxes access');
      if (unavailable > 0) { unavailable -= 1; return refuse(503, 'unavailable', 'no capacity right now'); }
      const uid = `sbx_0${++lastId}lab`;
      boxes.set(uid, { status: 'creating', version: 1, displayName: body.displayName, imageRef: body.imageRef ?? 'docker/sandbox-templates:shell-docker', resources: body.resources });
      return [202, view(uid)];
    }
    const [, uid, action] = path.match(/^\/v1\/sandboxes\/([^/]+)\/?(.*)$/) ?? [];
    const b = boxes.get(uid);
    if (uid && !b) return method === 'DELETE' ? [204] : refuse(404, 'notFound', 'no such sandbox');
    if (uid && action === '' && method === 'GET') {
      if (b.status === 'deleting') { boxes.delete(uid); return refuse(404, 'notFound', 'no such sandbox'); }
      if (settles[b.status]) { b.status = settles[b.status]; b.version += 1; }
      return [200, view(uid)];
    }
    if (uid && action === 'endpoint-credentials') return [200, { token: 'endpoint-labtoken', expireTime: new Date(Date.now() + 600_000).toISOString(), permissions: body.permissions, sandbox: `sandboxes/${uid}`, audience: host(uid) }];
    if (uid && (action === 'stop' || action === 'start' || (action === '' && method === 'DELETE'))) {
      if (!headers.get('if-match')) return refuse(428, 'failedPrecondition', 'If-Match is required');
      if (headers.get('if-match') !== `"${b.version}"`) return refuse(412, 'failedPrecondition', 'etag mismatch');
      if (action === 'stop' && b.status !== 'running') return refuse(409, 'failedPrecondition', `the sandbox is ${b.status}`);
      if (action === 'start' && b.status !== 'stopped') return refuse(409, 'failedPrecondition', `the sandbox is ${b.status}`);
      if (method === 'DELETE' && b.status === 'running' && url.searchParams.get('force') !== 'true') return refuse(409, 'failedPrecondition', 'the sandbox is running; set force to delete it');
      if (method === 'DELETE' && b.status === 'stopped') { boxes.delete(uid); return [204]; }
      b.status = { stop: 'stopping', start: 'starting', '': 'deleting' }[action]; b.version += 1;
      return [202, view(uid)];
    }
    if (path === '/v1/processes' && method === 'POST') {
      lastProcess += 1;
      return [201, { name: `processes/p_0${lastProcess}lab`, uid: `p_0${lastProcess}lab`, pid: 40 + lastProcess, state: 'running', lastStreamSequence: '0', receiptKind: 'fresh', label: `p_0${lastProcess}lab` }];
    }
    if (/^\/v1\/processes\/[^/]+\/output$/.test(path)) {
      const [out, exitCode] = run(requests.findLast((r) => r.path === '/v1/processes').body.cmd);
      return [200, { chunks: [out], nextResumeFrom: '1', exited: { exitCode } }];
    }
    return refuse(404, 'notFound', 'this route is not in the stand-in');
  }

  async function fetch(input, init) {
    const req = input instanceof Request ? input : new Request(input, init);
    const url = new URL(req.url);
    const path = url.pathname.replace(/^\/(sandboxes|api)/, '');
    const text = req.body ? await req.text() : '';
    const body = req.headers.get('content-type')?.includes('json') && text ? JSON.parse(text) : undefined;
    const [status, reply] = answer(req.method, path, url, req.headers, body);
    const record = { method: req.method, host: url.hostname, path, query: Object.fromEntries(url.searchParams),
      idempotencyKey: req.headers.get('idempotency-key') ?? undefined, ifMatch: req.headers.get('if-match') ?? undefined, body: structuredClone(body), status };
    for (const kit of record.body?.kits ?? []) kit.artifact.inline = `<${kit.artifact.inline.length} characters of base64>`;
    requests.push(record);
    appendFileSync(log, JSON.stringify(record) + '\n');
    return new Response(status === 204 ? null : JSON.stringify(reply), { status, headers: { 'content-type': 'application/json' } });
  }

  export const client = new Sandboxes({ accessToken: 'labtoken', transportRetries: 'none', fetch,
    endpointClientFactory: () => ({ fetch, transportRetries: 'none' }) });
  JS
  rm -f retry.mjs requests.jsonl
checks:
  - name: "A quiet service: one create, and the program prints the sandbox"
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh retry.mjs 2>&1; jq -r '.body | "\(.imageRef) \(.displayName) \(.resources.cpus)/\(.resources.memoryMib)"' requests.jsonl
    expect: |-
      sandboxes/sbx_02lab creating
      node:22 job-42 2/4096
  - name: "Two 503s, then success, all under `job-42-create`"
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh retry.mjs -e LAB_UNAVAILABLE=2 >/dev/null 2>&1; s=$?; echo "exit $s: $(jq -rs 'map("\(.idempotencyKey) \(.status)") | join(", ")' requests.jsonl)"
    expect: "exit 0: job-42-create 503, job-42-create 503, job-42-create 202"
  - name: "A service that stays busy: four attempts, then exit 1"
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh retry.mjs -e LAB_UNAVAILABLE=9 >/dev/null 2>&1; s=$?; echo "exit $s: $(jq -rs 'map("\(.idempotencyKey) \(.status)") | join(", ")' requests.jsonl)"
    expect: "exit 1: job-42-create 503, job-42-create 503, job-42-create 503, job-42-create 503"
  - name: "A 403 isn't retried"
    run: |
      cd /home/learner/lab/sdkapp && ./run.sh retry.mjs -e LAB_DENIED=1 >/dev/null 2>&1; s=$?; echo "exit $s: $(jq -rs 'map("\(.idempotencyKey) \(.status)") | join(", ")' requests.jsonl)"
    expect: "exit 1: job-42-create 403"
solution: |
  cd /home/learner/lab/sdkapp
  cat > retry.mjs <<'JS'
  import { RequestError } from '@docker/sandboxes';
  import { client } from './lab.mjs';

  const attempts = 4;
  for (let attempt = 1; ; attempt++) {
    try {
      const created = await client.create(
        { imageRef: 'node:22', displayName: 'job-42', resources: 'small' },
        { idempotencyKey: 'job-42-create', maxRetries: 0 },
      );
      console.log(created.name, created.status);
      break;
    } catch (error) {
      const retry = error instanceof RequestError && error.raw.code === 'unavailable' && attempt < attempts;
      if (!retry) {
        console.error(`gave up on attempt ${attempt}: ${error.raw?.code ?? error.message}`);
        process.exitCode = 1;
        break;
      }
    }
  }
  await client.close();
  JS
```

```mistakes Common mistakes
- **Putting a command line in `args`.** `['npm test']` is one argument: a program named `npm test`. Split it, or use `['sh', '-c', '…']` for shell syntax.
- **Trusting a successful call.** `processes.run()` resolves when a command exits 1. Check `exitCode`, and `incomplete` for `exec`.
- **Running without `timeoutMs`.** A hung command holds your program forever. And a timeout only stops your waiting; the process keeps running.
- **Using a handle after it changed.** `stop()`, `start()`, `delete()` and the waiters return new handles. An old one sends an old etag and gets 412. Use the newest, or `refresh()`.
- **Retrying in a loop without a key.** Each call gets a new idempotency key, so a create that succeeded behind a lost reply makes a second sandbox. Pass one key for the job and set `maxRetries: 0`.
- **Retrying everything.** `permissionDenied`, `invalidArgument` and quota refusals won't change by waiting. Retry `unavailable` and rate limits only.
- **Calling a 404 during deletion success.** Only a 204 or a finished `waitUntilDeleted()` confirms it. "An unexplained 404 does not confirm deletion" (from the README).
- **Relying on `withSandbox` to delete a running sandbox.** Its cleanup deletes without `force`. Stop the sandbox in the callback and check `cleanup.status`.
- **Setting a timeout without `onTimeout`.** The default action is `delete`. Say `stop` if the files matter.
- **Putting keys in `environment` or `args`.** Store them with `client.secrets.create()` and attach them by `secrets/…` name.
- **Treating a published port as private.** Its URL is public. Protect the app itself.
- **Leaving the SDK's environment overrides set.** An inherited `DOCKER_TOKEN_EXCHANGE_URL` sends your PAT elsewhere.
- **Thinking `close()` cleans up.** It clears local credentials and work. Sandboxes keep running and billing until you delete them.
```
