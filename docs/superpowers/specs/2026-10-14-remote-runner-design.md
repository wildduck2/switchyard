# Remote runner: design

Date: 2026-10-14. Approved in conversation in three parts. The user asked for the spec to be
written and implemented right away, so the spec doubles as the plan and its "Implementation
order" gives the commits.

## Goal

Run the runner and its Docker on one machine and use the course in a browser on another. That
other machine can be on the same network (a Mac runs the runner, a laptop opens the course) or the
runner can be on a VM online.

Today none of that works:

- The page always opens `ws://127.0.0.1:<port>` on the browser's own machine.
- The runner listens on its own machine's 127.0.0.1 only.
- VS Code and the lesson ports are published on that loopback too.

## What stays the same

- By default the runner listens on `127.0.0.1:4839` and nothing else changes for a learner who
  runs everything on one machine. Their pair link stays the same.
- The pairing code, the origin check, `/health` and `verify` are unchanged.
- One learner per runner. A runner on a network is still one learner's sandbox.

## Runner

### Options

| Option | Meaning |
| --- | --- |
| `--host <address>` | Where the runner listens. Default `127.0.0.1`. `0.0.0.0` (or `::`) listens on every network the machine has; one address listens on that network only. An IP address or `localhost`. |
| `--url <url>` | The address browsers use for the runner, `http(s)://host[:port]`, no path. It is needed behind an HTTPS proxy or a tunnel, or on a VM whose public address is not on its network card. Default: see below. |
| `--tls-cert <file>`, `--tls-key <file>` | Serve `https` and `wss` from these PEM files. Both or neither. |

Mistakes are refused at start-up with one line each. The cases are a `--url` that isn't
`http(s)://host[:port]`, one TLS file without the other, a TLS file that can't be read, and a
`--host` that isn't an IP address or `localhost`.

### The default URL

- Scheme: `https` with TLS, else `http`. Port: `--port`.
- A single address gives that address, a loopback one too: `127.0.0.1` for `localhost`, `[::1]`
  for `::1`. IPv6 is written in brackets.
- `0.0.0.0` or `::` gives the host of an `--origin` that is one of this machine's addresses. That
  is the common LAN case, with the app served from this machine. `0.0.0.0` listens on IPv4 alone,
  so it takes only an IPv4 one; `::` listens on both. Failing that, it gives the machine's first
  non-internal IPv4 address, and failing that, `127.0.0.1`.

### The Host check

This is the DNS-rebinding guard. A request's `Host` header must be one of:

- `localhost`, `127.0.0.1` or `[::1]` at the port, always;
- the URL's host, as `URL.host` writes it, so without the port when it is the scheme's default;
- when listening beyond loopback, each address of the machine's network interfaces at the port.

The comparison ignores case. Any other name is refused with 403. A WebSocket refused this way is
logged as "Refused a connection for host X. If X is this machine, start the runner with
--url http://X". A plain request is not logged.

### The pair link

`<app url>/#/sandbox?pair=<code>`, plus `&runner=<url, encoded>` when the URL isn't
`http://127.0.0.1:4839`. Old links with `&port=` keep working in the page.

### Start-up output

- `Listening` shows the URL. When it listens on all networks it says so, as in
  `http://192.168.1.28:4839 (all networks)`.
- Listening beyond loopback without TLS prints a warning. It says that anyone on those networks
  who has the pairing code can use the sandbox, and that the code, the terminals and the editor
  cross the network unencrypted. It points to `--tls-cert`/`--tls-key` or an HTTPS proxy for
  networks the learner doesn't trust.

### VS Code through the runner

Every request and WebSocket whose path starts with `/<editor token>/` (or is `/<editor token>`
alone) is forwarded to `http://127.0.0.1:<editor host port>` with the same path and query.

- The token is compared in constant time against the sandbox's current one. A sandbox with no
  editor, or any other token, gets 404.
- The Host check applies. The origin check does not, since VS Code's own page, served from the
  runner's origin, opens these sockets.
- HTTP: the method, headers (minus hop-by-hop ones) and body go upstream, and `Host` is kept as
  the browser sent it. VS Code builds the address its page connects back to from `Host`, and the
  gate drops `x-forwarded-host`, so a kept `Host` makes the page connect back to the runner's URL.
  Responses come back as they are: compressed bodies stay compressed (`decompress: false`) and
  redirects are passed on (`redirect: "manual"`). Hop-by-hop headers and `content-length` are
  dropped, so the runner frames the body itself.
- WebSocket: the runner upgrades the browser's connection and opens one to the gate. That one gets
  the browser's headers minus hop-by-hop and `Sec-WebSocket-*` ones, so `Host`, `Origin` and the
  cookies are kept. What the browser sends before the gate answers is queued. After that, text
  passes as text and binary as binary, both ways. Closing either side closes the other with the
  same code when that code may be sent (1000 or 3000-4999). Otherwise the gate's side gets 1000,
  as for a closed tab's 1001, and the browser's side gets 1011, as for a gate that went away.
- A gate that doesn't answer gets 502 for HTTP, and 1011 for a WebSocket.

The gate in node 1 is unchanged and stays published on the runner machine's 127.0.0.1 only.

### Lesson ports

Node 1's ports are published on `--host`, the address the runner listens on, and checked free on
that address. Ports on a VM's public address are open to the whole internet. The README says so
and gives the SSH tunnel as the private alternative.

### Protocol

`PROTOCOL` goes from 5 to 6. A page of this version loads the editor through the runner, which
an older runner can't serve, so a mismatched pair gets the existing advice instead of a broken
editor.

## Web app

- The pairing is saved as `{ token, url }`. An old `{ token, port }` reads as
  `http://127.0.0.1:<port>`.
- The pair link's `runner=` sets the URL, and the old `port=` gives `http://127.0.0.1:<port>`.
  A loopback URL pairs at once. Any other address asks first, "Pair this browser with the runner
  at <host>?", so a link can't quietly send the learner's terminals to someone else's machine.
- The paste field takes the pairing code or the whole pair link.
- The WebSocket goes to the URL with `ws`/`wss` for `http`/`https`. The editor loads from
  `<url>/<editor token>/?…`, on one machine too.
- Mixed content: an `https` page can't open `ws://` to an address that isn't loopback. The page
  says so plainly ("Runner blocked", with what to do) and stops retrying, instead of showing
  "Nothing answers".
- The texts that say `127.0.0.1:<port>` show the URL's host. "Ports on localhost" becomes
  "Ports on <host>", which is still `localhost` for a loopback URL.
- The "Start the runner" step adds a line for a runner on another machine: the command with
  `--host 0.0.0.0 --origin <this page's origin>`, then open the pair link it prints in this
  browser.

## Security notes

- The pairing code stays the key. It's 144 random bits, checked in constant time, and a socket
  without a hello is closed after 5 s.
- Beyond loopback without TLS, the code, terminal traffic and the editor token cross the network
  in clear text. The runner warns at start-up and the README says when that is acceptable (a
  home network you trust) and when it isn't.
- The editor proxy forwards only the current editor token's paths, and only to the runner
  machine's 127.0.0.1. It is not an open proxy.
- The Host check keeps DNS rebinding out: IP literals and the configured URL are the only names
  accepted.

## README

A section "Running it on another machine" with three recipes:

1. **Same network.** `bunx switchyard-runner --host 0.0.0.0 --origin <app origin>`, then open the
   printed pair link on the other machine. The macOS firewall may ask to allow incoming
   connections. An `https` app can't reach a plain `http` runner on another machine, so use the
   app over `http` or give the runner TLS.
2. **A VM online with HTTPS.** Either the runner's own TLS (`--tls-cert`/`--tls-key` with Let's
   Encrypt files and `--url https://name:4839`), or Caddy in front (`reverse_proxy
   127.0.0.1:4839`, runner left on loopback with `--url https://name`).
3. **A tunnel.** `ssh -L 4839:127.0.0.1:4839 vm` and the default pair link. Add `-L` for each
   lesson port wanted.

## Testing

- Runner unit tests:
  - options to listen address, URL and TLS, and the default URL;
  - the allowed hosts and `hostOk`;
  - the pair link;
  - the editor proxy, HTTP and WebSocket, against a fake upstream. The fake checks the kept
    `Host`, a compressed body passed through, a redirect passed on, text and binary frames both
    ways, close both ways, 404 for a wrong token and 502 for no upstream;
  - lesson ports published on the given host;
  - TLS `/health` with a self-signed certificate made at test time, skipped without `openssl`.
- Web unit tests: reading a pair link (new and old), the saved pairing (new and old), the socket
  and editor URLs, the mixed-content check, the shown host, and the pairing offer.
- Manual: from this Mac through its LAN address (the non-loopback path), then the user's laptop
  on the LAN, covering terminals, a check, a reset, VS Code and a lesson port. The runner's `dist`
  is rebuilt and the user restarts their runner with the new flags.

## Out of scope (follow-ups)

- Lesson texts that tell the learner to open `localhost:<port>` in their own browser.
- `verify` against a runner on another machine. It still connects to `127.0.0.1`.
- Lesson ports forwarded through the runner.
- More than one learner per runner.

## Implementation order

1. Runner: `address.ts` (options, the default URL, allowed hosts, `hostOk`, the pair link). The
   server takes the allowed hosts; `PROTOCOL` 6.
2. Runner: the editor proxy (HTTP and WebSocket) in the server.
3. Runner: `--host`, `--url` and the TLS options in `index.ts`, TLS in the server, lesson ports
   on the host, start-up output and warning, help and README.
4. Web: `runner-url.ts`, the pairing as `{ token, url }`, the pair link and its offer, the paste
   field, socket and editor URLs, the blocked status and the texts.
5. Rebuild the runner's `dist`, run the suites and the gate, and test by hand over the LAN
   address.
