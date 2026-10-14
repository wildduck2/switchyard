---
id: debugging-apps
title: Debugging apps in containers
summary: "A debugger on your machine and a program in a container talk over a network port: the runtime's debug server listens, the debugger connects. Get that connection right for Node's inspector and Python's debugpy: the address inside the container, a port published on loopback only, the Host check that refuses names, waiting for the debugger, path mappings, and a Compose file that switches debugging on. Drive both with small protocol clients to see exactly what an IDE does, and know when `docker debug` is the better tool."
minutes: 22
objectives:
  - Start Node's inspector and Python's debugpy in a container so a debugger on the host can attach, and only from the host
  - Explain what a debugger does over the connection, and why a debug port must never be public
  - Map paths between the container and your editor, and hold a program until the debugger is attached
  - Switch debugging on with a Compose override file, and choose between a debugger, `docker exec` and `docker debug`
sources:
  - title: "Node.js: debugging guide"
    url: https://nodejs.org/learn/getting-started/debugging
  - title: debugpy
    url: https://github.com/microsoft/debugpy
  - title: docker debug
    url: https://docs.docker.com/reference/cli/docker/debug/
resources:
  - title: "Chrome DevTools Protocol"
    url: https://chromedevtools.github.io/devtools-protocol/
    kind: reference
    note: "The protocol Node's inspector speaks: Debugger.setBreakpointByUrl, Debugger.paused and the rest."
  - title: "Debug Adapter Protocol"
    url: https://microsoft.github.io/debug-adapter-protocol/
    kind: reference
    note: "The protocol debugpy speaks, and most editors use for every language."
  - title: "VS Code: Node.js debugging, attaching to remote programs"
    url: https://code.visualstudio.com/docs/nodejs/nodejs-debugging#_remote-debugging
    kind: guide
    note: "The attach configuration with address, port, localRoot and remoteRoot."
  - title: "JPDA: connection and invocation details"
    url: https://docs.oracle.com/en/java/javase/21/docs/specs/jpda/conninv.html
    kind: reference
    note: "Java's -agentlib:jdwp options: address, server and suspend."
  - title: "Delve: dlv exec"
    url: https://github.com/go-delve/delve/blob/master/Documentation/usage/dlv_exec.md
    kind: reference
    note: "Go's debugger in headless mode, and the build flags it needs."
---

## A debugger is a network client

Stepping through code in a container needs no Docker feature. The runtime starts a **debug server** inside the process, listening on a TCP port; your debugger, in an editor on the host, connects to it and sends commands: set a breakpoint, pause, read a variable, continue. So attaching is networking, the subject of [[networking]]:

- the debug server must listen on an address the connection can reach, inside the container;
- the port must be published, so the host can reach it;
- nobody else must reach it, because whoever connects can run any code in the process.

The examples use this server, `/root/debug/app.js` on node1, run from `node:24-alpine` with the folder mounted read-only at `/app`:

```js
const http = require("node:http");
let hits = 0;
http.createServer((req, res) => {
  hits++;
  const body = `hit ${hits} on ${req.url}\n`;
  res.end(body);
}).listen(3000, () => console.log("listening on 3000"));
```

## Node's inspector: the address

`node --inspect` starts the inspector on `127.0.0.1:9229`. Published as usual, it cannot be reached:

```console runnable
$ docker run -d --name dbg -p 127.0.0.1:9229:9229 -v /root/debug:/app:ro -w /app node:24-alpine node --inspect app.js
758ede228662a3faa53aaa5dc08e3021db2525e62bd5a5909bd55b088242724a
$ docker logs dbg
Debugger listening on ws://127.0.0.1:9229/8438cc54-1d53-4044-84f6-1e44f68a909a
For help, see: https://nodejs.org/learn/getting-started/debugging
listening on 3000
$ curl -sS localhost:9229/json/list
curl: (56) Recv failure: Connection reset by peer
$ docker exec dbg netstat -tln
Active Internet connections (only servers)
Proto Recv-Q Send-Q Local Address           Foreign Address         State
tcp        0      0 127.0.0.1:9229          0.0.0.0:*               LISTEN
tcp        0      0 :::3000                 :::*                    LISTEN
```

- `docker logs` shows the inspector's first line, `Debugger listening on ws://127.0.0.1:9229/…`: a WebSocket URL on the container's loopback.
- `curl -sS` is silent except for errors; `(56)` is curl's code for a connection that broke while receiving.
- `netstat -tln` (BusyBox's, in the Alpine image) lists **t**CP sockets that are **l**istening, with **n**umeric addresses. The inspector listens on `127.0.0.1:9229`; the app, which called `listen(3000)` without an address, on `:::3000`, every IPv6 and IPv4 address.

`127.0.0.1` inside the container is the container's own loopback. A published port forwards to the container's address on its network, `172.17.0.x`, where nothing listens on 9229, so Docker accepts the connection on the host side and it is reset. The same happens to any server that binds to loopback in a container.

Listen on every address of the container, and publish on the host's loopback only. The container goes on a user-defined network, `apinet`, used again below:

```console runnable
$ docker rm -f -v dbg
dbg
$ docker network create apinet
7e5a5d1e63a822c7744aa994fd3122bfbc2a39efe7c7d018f78637ca383613ba
$ docker run -d --name api --network apinet -p 127.0.0.1:9229:9229 -p 127.0.0.1:3000:3000 -v /root/debug:/app:ro -w /app node:24-alpine node --inspect=0.0.0.0:9229 app.js
dd007f6ca528a33fb94ae7986bce5ffe4812cf043cf9a74e602e5036329e352d
$ docker logs api
Debugger listening on ws://0.0.0.0:9229/de7425ac-ae69-4e33-b9dd-58bb6e05f88c
For help, see: https://nodejs.org/learn/getting-started/debugging
listening on 3000
$ docker port api
3000/tcp -> 127.0.0.1:3000
9229/tcp -> 127.0.0.1:9229
```

`--inspect=0.0.0.0:9229` gives address and port; `--inspect=9229` would change only the port. `docker port` confirms both ports are published on `127.0.0.1` of the node. That is the security half: `-p 9229:9229` would publish the debugger on every interface of the host, to anyone on its network.

## What the inspector offers

The inspector answers two HTTP requests, which is how a debugger discovers it:

```console runnable
$ curl -s localhost:9229/json/list
[ {
  "description": "node.js instance",
  "devtoolsFrontendUrl": "devtools://devtools/bundled/js_app.html?experiments=true&v8only=true&ws=localhost:9229/de7425ac-ae69-4e33-b9dd-58bb6e05f88c",
  "devtoolsFrontendUrlCompat": "devtools://devtools/bundled/inspector.html?experiments=true&v8only=true&ws=localhost:9229/de7425ac-ae69-4e33-b9dd-58bb6e05f88c",
  "faviconUrl": "https://nodejs.org/static/images/favicons/favicon.ico",
  "id": "de7425ac-ae69-4e33-b9dd-58bb6e05f88c",
  "title": "app.js",
  "type": "node",
  "url": "file:///app/app.js",
  "webSocketDebuggerUrl": "ws://localhost:9229/de7425ac-ae69-4e33-b9dd-58bb6e05f88c"
} ]
$ curl -s localhost:9229/json/version
{
  "Browser": "node.js/v24.21.0",
  "Protocol-Version": "1.1"
}
```

- `/json/list` has one entry per debuggable target; a Node process has one.
- `title` and `url` name the script **as the container sees it**, `/app/app.js`.
- `webSocketDebuggerUrl` is where the debugger connects. The UUID in it, also the `id`, is new every time the process starts, which is why the two runs above show different ones and why a debugger reads it from `/json/list` rather than remembering it. Chrome's `chrome://inspect` page does exactly that for `localhost:9229`.
- `devtoolsFrontendUrl` opens Chrome's DevTools on this process; `devtoolsFrontendUrlCompat` opens the older inspector page.
- `/json/version` names the runtime, Node 24.21.0 in the image, and the protocol version.

Over the WebSocket, the debugger speaks the **Chrome DevTools Protocol**: each request is JSON with an `id`, a `method` and `params`; the reply carries the same `id`, and events, such as "paused", carry a `method` and no `id`. `/root/debug/client.mjs` does what an IDE does to stop at a breakpoint. It uses only what Node 24 has built in, `fetch` and `WebSocket`:

```js
const [target] = await (await fetch("http://localhost:9229/json/list")).json();
const ws = new WebSocket(target.webSocketDebuggerUrl);
let id = 0;
const pending = new Map();
const send = (method, params = {}) => new Promise((resolve) => {
  pending.set(++id, resolve);
  ws.send(JSON.stringify({ id, method, params }));
});
ws.onmessage = async (event) => {
  const msg = JSON.parse(event.data);
  if (msg.id) return pending.get(msg.id)(msg);
  if (msg.method !== "Debugger.paused") return;
  const frame = msg.params.callFrames[0];
  console.log("paused at line", frame.location.lineNumber + 1, "in", frame.functionName || "(anonymous)");
  const r = await send("Debugger.evaluateOnCallFrame", { callFrameId: frame.callFrameId, expression: "body" });
  console.log("body =", JSON.stringify(r.result.result.value));
  await send("Debugger.resume");
};
ws.onopen = async () => {
  await send("Debugger.enable");
  const bp = await send("Debugger.setBreakpointByUrl", { url: "file:///app/app.js", lineNumber: 5 });
  console.log("breakpoint", bp.result.breakpointId);
  const text = await (await fetch("http://localhost:3000/orders")).text();
  console.log("response:", text.trim());
  ws.close();
};
```

Run with node1's own Node:

```console runnable
$ node client.mjs
breakpoint 1:5:0:file:///app/app.js
paused at line 6 in (anonymous)
body = "hit 1 on /orders\n"
response: hit 1 on /orders
```

Step by step:

1. `send` gives each request the next `id` and keeps a promise for its reply; `onmessage` resolves it when a message with that `id` comes back.
2. `Debugger.enable` turns debugging on for this session.
3. `Debugger.setBreakpointByUrl` sets a breakpoint by the **container's** path. The protocol counts lines from 0, so `lineNumber: 5` is line 6, `res.end(body);`. The reply's `breakpointId`, `1:5:0:file:///app/app.js`, spells out line 5, column 0 and the URL.
4. The request to `/orders` runs the handler, which stops on line 6: V8 sends a `Debugger.paused` event with the call stack, `callFrames`. The handler is an arrow function, so its `functionName` is empty and the client prints `(anonymous)`.
5. `Debugger.evaluateOnCallFrame` evaluates `body` in the paused function's scope: `"hit 1 on /orders\n"`.
6. `Debugger.resume` lets the handler finish, and `fetch` gets its response.

The container's log records the session, and the app keeps serving after the debugger leaves:

```console runnable
$ curl -s localhost:3000/again
hit 2 on /again
$ docker logs api
Debugger listening on ws://0.0.0.0:9229/de7425ac-ae69-4e33-b9dd-58bb6e05f88c
For help, see: https://nodejs.org/learn/getting-started/debugging
listening on 3000
Debugger attached.
Debugger ending on ws://0.0.0.0:9229/de7425ac-ae69-4e33-b9dd-58bb6e05f88c
For help, see: https://nodejs.org/learn/getting-started/debugging
```

`evaluateOnCallFrame` evaluated `body`; it would evaluate `require("child_process").execSync("…")` just as willingly, as the process's user. That is why a debug port is **remote code execution** for whoever reaches it, and belongs on `127.0.0.1` of a development machine, never on a server.

## The Host check

A debugger in another container on the same network would use the service's name. The inspector refuses it:

```console runnable
$ docker run --rm --network apinet alpine:3.22 wget -qO- http://api:9229/json/version
wget: server returned error: HTTP/1.0 400 Bad Request
$ docker run --rm --network apinet alpine:3.22 wget -qO- --header "Host: localhost:9229" http://api:9229/json/version
{
  "Browser": "node.js/v24.21.0",
  "Protocol-Version": "1.1"
}
$ docker inspect api --format '{{.NetworkSettings.Networks.apinet.IPAddress}}'
172.18.0.2
$ curl -s -i -H "Host: api:9229" http://172.18.0.2:9229/json/version
HTTP/1.0 400 Bad Request
Content-Type: text/html; charset=UTF-8

WebSockets request was expected
$ curl -s http://172.18.0.2:9229/json/version
{
  "Browser": "node.js/v24.21.0",
  "Protocol-Version": "1.1"
}
```

- `wget -qO-` is quiet (`-q`) and writes the body to standard output (`-O-`). By name, `api:9229`, the answer is `400 Bad Request`.
- The same request with `--header "Host: localhost:9229"` works: it is the `Host` header that is refused, not the connection.
- From node1, by the container's IP address on `apinet` (from `docker inspect`), curl's `-i` shows the headers: a request whose `Host` is `api:9229` gets `WebSockets request was expected`, a message that does not say what is wrong. The same address with curl's own `Host`, the IP, works.

Node's inspector answers only when the `Host` header is `localhost` or an IP address. It defends against **DNS rebinding**, where a web page in your browser makes its own name resolve to `127.0.0.1` and then talks to your local ports as if it were the page's server. From the host through a published port the header is `localhost`, one more reason to debug that way.

```quiz
id: inspect-address
question: "A container runs `node --inspect app.js` and publishes `-p 127.0.0.1:9229:9229`. `curl localhost:9229/json/list` on the host fails with `Connection reset by peer`. Why?"
options:
  - text: "The inspector listens on the container's own 127.0.0.1, which the published port does not reach"
    correct: true
  - text: "The Host header is not localhost"
    why: "curl sends `Host: localhost:9229`, which the inspector accepts."
  - text: "Publishing on 127.0.0.1 blocks the host's own connections"
    why: "It allows exactly those, and no others."
  - text: "The inspector only speaks WebSocket, not HTTP"
    why: "It answers `/json/list` and `/json/version` over HTTP."
explain: "Use `--inspect=0.0.0.0:9229` in the container, and keep the host side on 127.0.0.1."
```

## Waiting for the debugger

A bug in startup code is over before you can attach. `--inspect-wait` starts the inspector and waits for a debugger before running the script; `--inspect-brk` also pauses on the script's first line.

```console runnable
$ docker rm -f -v api && docker network rm apinet
api
apinet
$ docker run -d --name dbg -p 127.0.0.1:9229:9229 -p 127.0.0.1:3000:3000 -v /root/debug:/app:ro -w /app node:24-alpine node --inspect-wait=0.0.0.0:9229 app.js
8a1ec7358e260c06b7c5f3b3d3c6b2a576b68a5c6b01e9af41b9b281a711cc48
$ docker logs dbg
Debugger listening on ws://0.0.0.0:9229/d7e9111f-b9fc-4a20-b6b3-1aeed39f8930
For help, see: https://nodejs.org/learn/getting-started/debugging
$ curl -sS -m 2 localhost:3000
curl: (56) Recv failure: Connection reset by peer
```

`listening on 3000` never appeared, and nothing listens on port 3000: the script has not started. A debugger that attaches sends `Runtime.runIfWaitingForDebugger` when it is ready. A five-line client can send just that (`--input-type=module` lets `-e` code use `await`):

```console runnable
$ node --input-type=module -e '
const [t] = await (await fetch("http://localhost:9229/json/list")).json();
const ws = new WebSocket(t.webSocketDebuggerUrl);
ws.onopen = () => { ws.send(JSON.stringify({ id: 1, method: "Runtime.runIfWaitingForDebugger" })); };
ws.onmessage = (e) => { console.log("reply:", e.data); ws.close(); };
'
reply: {"id":1,"result":{}}
$ curl -s localhost:3000/after-attach
hit 1 on /after-attach
$ docker logs dbg
Debugger listening on ws://0.0.0.0:9229/d7e9111f-b9fc-4a20-b6b3-1aeed39f8930
For help, see: https://nodejs.org/learn/getting-started/debugging
Debugger attached.
Debugger ending on ws://0.0.0.0:9229/d7e9111f-b9fc-4a20-b6b3-1aeed39f8930
For help, see: https://nodejs.org/learn/getting-started/debugging
listening on 3000
```

The reply, `{"id":1,"result":{}}`, is an empty success. Only then did the script run: `listening on 3000` comes after the debugger attached and left. A real debugger sets its breakpoints first and sends `runIfWaitingForDebugger` last, so a breakpoint in startup code is hit.

## Paths: the container's and yours

A debugger shows the container's files by their paths in the container, `/app/app.js`. To put a breakpoint in the file open in your editor, say `~/src/api/app.js`, it needs a mapping between the two. In VS Code, an attach configuration in `.vscode/launch.json`:

```json
{
  "type": "node",
  "request": "attach",
  "name": "Attach to api",
  "address": "localhost",
  "port": 9229,
  "localRoot": "${workspaceFolder}",
  "remoteRoot": "/app"
}
```

- `"request": "attach"` connects to a running process instead of starting one.
- `address` and `port` are the published port.
- `localRoot` is replaced by `remoteRoot` in every path the editor sends, and the other way round in every path it receives. `${workspaceFolder}` is the folder open in VS Code.

The files must be the same on both sides, as with a bind mount here or an image built from the same commit; otherwise breakpoints land on the wrong lines.

## Python with debugpy

Python's debugger for editors is **debugpy**, which speaks the **Debug Adapter Protocol** (DAP), the protocol most editors use for every language. It is a pip package, so it goes in a debug image, `/root/debug/Dockerfile.debug`:

```dockerfile
FROM python:3.14-slim
RUN pip install --no-cache-dir debugpy==1.8.22
WORKDIR /app
COPY app.py .
CMD ["python", "-Xfrozen_modules=off", "-m", "debugpy", "--listen", "0.0.0.0:5678", "--wait-for-client", "app.py"]
```

- `-m debugpy --listen 0.0.0.0:5678 app.py` runs `app.py` under debugpy, with the debug server on port 5678 of every address, for the same reason as Node's.
- `--wait-for-client` is Node's `--inspect-wait`: nothing runs until a debugger attaches.
- `-Xfrozen_modules=off` avoids a warning, shown below.

The app is the same server in Python, `/root/debug/app.py`:

```python
from http.server import BaseHTTPRequestHandler, HTTPServer

hits = 0

class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        global hits
        hits += 1
        body = f"hit {hits} on {self.path}\n".encode()
        self.send_response(200)
        self.end_headers()
        self.wfile.write(body)

print("listening on 8000", flush=True)
HTTPServer(("0.0.0.0", 8000), Handler).serve_forever()
```

Built with `docker build -t dbg-py -f Dockerfile.debug .` (its output left out):

```console runnable
$ docker run --rm dbg-py pip show debugpy
Name: debugpy
Version: 1.8.22
Summary: An implementation of the Debug Adapter Protocol for Python
Home-page: https://aka.ms/debugpy
Author: Microsoft Corporation
Author-email: ptvshelp@microsoft.com
License: MIT
Location: /usr/local/lib/python3.14/site-packages
Requires:
Required-by:
```

`Requires:` is empty: debugpy has no dependencies. Run without `-Xfrozen_modules=off` and without waiting, it warns first:

```console runnable
$ docker run -d --name frozen dbg-py python -m debugpy --listen 0.0.0.0:5678 app.py
…
$ docker logs frozen
0.00s - Debugger warning: It seems that frozen modules are being used, which may
0.00s - make the debugger miss breakpoints. Please pass -Xfrozen_modules=off
0.00s - to python to disable frozen modules.
0.00s - Note: Debugging will proceed. Set PYDEVD_DISABLE_FILE_VALIDATION=1 to disable this validation.
listening on 8000
```

(the container's ID left out). Since Python 3.11, some standard modules load from bytecode frozen into the interpreter, which a debugger cannot map to source files; `-Xfrozen_modules=off` loads them from files. The warning is harmless for your own code, which is never frozen. Now the image's own command, which waits:

```console runnable
$ docker rm -f -v frozen
frozen
$ docker run -d --name dbgpy -p 127.0.0.1:5678:5678 -p 127.0.0.1:8000:8000 dbg-py
0fa697d549babedc33b673a284cd1953b42ccd643d76cbe1a55447a93da69537
$ until docker exec dbgpy grep -q ":162E 00000000:0000 0A" /proc/net/tcp; do sleep 0.2; done
$ docker logs dbgpy
$ curl -sS -m 2 localhost:8000
curl: (56) Recv failure: Connection reset by peer
```

- The `until` loop waits for port 5678 to listen, without connecting to it (why that matters is below). `/proc/net/tcp` lists the container's TCP sockets with addresses in hex: `:162E` is port 5678, `00000000:0000` is "no remote end", and state `0A` is LISTEN.
- `docker logs` prints nothing: `app.py` has not run, so `listening on 8000` has not been printed.
- Port 8000 resets like Node's port 3000 did.

`/root/debug/dap.py` does what an editor does, in 59 lines of Python. DAP messages are JSON behind a `Content-Length` header, like HTTP:

```python
import json, socket, threading, urllib.request

sock = socket.create_connection(("localhost", 5678))
reader = sock.makefile("rb")
seq = 0

def send(command, **arguments):
    global seq
    seq += 1
    body = json.dumps({"seq": seq, "type": "request", "command": command, "arguments": arguments}).encode()
    sock.sendall(b"Content-Length: %d\r\n\r\n" % len(body) + body)

def receive():
    length = int(reader.readline().split(b":")[1])
    reader.readline()
    return json.loads(reader.read(length))

def wait_for(kind, name):
    while True:
        msg = receive()
        if msg["type"] == kind and msg.get("event", msg.get("command")) == name:
            return msg

def get(url):
    while True:
        try:
            return urllib.request.urlopen(url).read().decode()
        except OSError:
            pass

send("initialize", adapterID="python", clientID="switchyard", linesStartAt1=True, columnsStartAt1=True, pathFormat="path")
wait_for("response", "initialize")
send("attach", justMyCode=True, pathMappings=[{"localRoot": "/root/debug", "remoteRoot": "/app"}])
wait_for("event", "initialized")
send("setBreakpoints", source={"path": "/root/debug/app.py"}, breakpoints=[{"line": 10}])
bp = wait_for("response", "setBreakpoints")["body"]["breakpoints"][0]
print("breakpoint: verified =", bp["verified"], "line", bp["line"])
send("configurationDone")
wait_for("response", "attach")

result = {}
threading.Thread(target=lambda: result.update(text=get("http://localhost:8000/orders"))).start()
stopped = wait_for("event", "stopped")["body"]
print("stopped:", stopped["reason"], "thread", stopped["threadId"])
send("stackTrace", threadId=stopped["threadId"], levels=1)
frame = wait_for("response", "stackTrace")["body"]["stackFrames"][0]
print("frame:", frame["name"], frame["source"]["path"], "line", frame["line"])
send("evaluate", expression="body", frameId=frame["id"], context="repl")
print("body =", wait_for("response", "evaluate")["body"]["result"])
send("continue", threadId=stopped["threadId"])
wait_for("response", "continue")
send("disconnect")
wait_for("response", "disconnect")
while "text" not in result:
    pass
print("response:", result["text"].strip())
```

```console runnable
$ python3 dap.py
breakpoint: verified = True line 10
stopped: breakpoint thread 1
frame: do_GET /root/debug/app.py line 10
body = b'hit 1 on /orders\n'
response: hit 1 on /orders
$ docker logs dbgpy
listening on 8000
172.17.0.1 - - [28/Sep/2026 22:56:30] "GET /orders HTTP/1.1" 200 -
```

The session, request by request:

1. `initialize` says who the client is and how it counts: lines and columns from 1, paths as file paths.
2. `attach` joins the waiting program. `justMyCode` stops only in your code, not in the standard library; `pathMappings` is VS Code's `localRoot`/`remoteRoot` again.
3. The `initialized` event invites the configuration: `setBreakpoints` on line 10, `self.send_response(200)`, by the **local** path, `/root/debug/app.py`. debugpy maps it to `/app/app.py` and answers `verified: True`.
4. `configurationDone` ends the configuration. With `--wait-for-client`, the program starts only now, so the breakpoint is in place for its first request, and the `attach` response arrives.
5. A thread requests `/orders`, retrying until port 8000 answers. The `stopped` event gives the reason and the thread.
6. `stackTrace` with `levels: 1` returns the top frame, `do_GET`, with the local path again: debugpy translated both ways.
7. `evaluate` reads `body` in that frame, `b'hit 1 on /orders\n'` (bytes, after `.encode()`).
8. `continue` lets the handler finish, and `disconnect` ends the session; the program keeps running.

The log's `172.17.0.1` is the default bridge's gateway: the request came in through the published port. In VS Code the same attach is:

```json
{
  "name": "Attach to worker",
  "type": "debugpy",
  "request": "attach",
  "connect": { "host": "localhost", "port": 5678 },
  "pathMappings": [{ "localRoot": "${workspaceFolder}", "remoteRoot": "/app" }]
}
```

### A readiness probe becomes the client

With `--wait-for-client`, debugpy takes the **first** connection as its debugger. A readiness check that opens and closes a connection to port 5678 is that first connection:

```console runnable
$ docker rm -f -v dbgpy && docker run -d --name dbgpy -p 127.0.0.1:5678:5678 -p 127.0.0.1:8000:8000 dbg-py
…
$ until docker exec dbgpy grep -q ":162E 00000000:0000 0A" /proc/net/tcp; do sleep 0.2; done
$ python3 -c 'import socket; socket.create_connection(("localhost", 5678)).close()'
$ timeout 20 python3 dap.py; echo "exit=$?"
Terminated
exit=143
$ docker exec dbgpy awk '$2 ~ /:162E$/ {print $2, $3, $4}' /proc/net/tcp
00000000:162E 00000000:0000 0A
020011AC:162E 010011AC:BBC0 08
$ docker logs dbgpy
$ curl -sS -m 2 localhost:8000
curl: (56) Recv failure: Connection reset by peer
```

(`docker rm` and `docker run` printed the name and the ID.)

- The one-line Python probe connected and closed, as a TCP health check does.
- `dap.py` connected after it and got no answer at all; `timeout 20` killed it after 20 seconds, and 143 is 128 plus SIGTERM's 15. In other runs while writing this lesson, the same client failed at once with `ConnectionResetError: [Errno 104] Connection reset by peer`.
- `awk` prints the local address, remote address and state of the sockets on port 5678. The listening socket is still there (`0A`), and so is the probe's connection, in state `08`, CLOSE_WAIT: the probe closed its end, and debugpy, holding it as its client, never closed its own. `020011AC` is 172.17.0.2 and `010011AC` 172.17.0.1, bytes in reverse order.
- The logs are still empty and port 8000 still resets: the program waits for a debugger that already came and went.

Wait for a debug port without connecting to it, as the `until` loop does, and never give it a health check.

```quiz
id: path-mapping
question: "Breakpoints you set in VS Code on `~/src/worker/app.py` are never hit. The container runs the same code as `/app/app.py`, and the debugger is attached. What is missing?"
options:
  - text: "A path mapping from the local folder to `/app`"
    correct: true
  - text: "`-Xfrozen_modules=off`"
    why: "That concerns standard modules frozen into Python; your own file is never frozen."
  - text: "Publishing the port on 0.0.0.0"
    why: "The debugger is attached, so the connection works."
  - text: "`--wait-for-client`"
    why: "Waiting helps with startup code; breakpoints in request handlers work without it."
explain: "The debugger sends breakpoints by path. Without `pathMappings` (or `localRoot`/`remoteRoot`), `~/src/worker/app.py` matches no file in the container."
```

```quiz
id: probe-client
question: "A Compose service runs debugpy with `--wait-for-client` and has a healthcheck that opens a TCP connection to port 5678. The app never starts, and your editor cannot attach. Why?"
options:
  - text: "debugpy took the healthcheck's connection as its debugger, and waits on it"
    correct: true
  - text: "Healthchecks block published ports until they pass"
    why: "A healthcheck changes the container's health status, not its ports."
  - text: "The healthcheck restarts the container every time it fails"
    why: "Plain Docker never restarts a container for being unhealthy."
  - text: "Port 5678 must be published on 0.0.0.0 for a healthcheck"
    why: "Healthchecks run inside the container and need no published port."
explain: "With `--wait-for-client` the first connection is the client. Wait for the port by reading `/proc/net/tcp` instead of connecting, and do not health-check a debug port."
```

## Other runtimes

The pattern is the same everywhere: a debug server in the process, an address inside the container, a port published on loopback, path mappings. Two more runtimes, from their documentation (not run in this course):

| Runtime | Debug server | What to know |
| --- | --- | --- |
| Java | `java -agentlib:jdwp=transport=dt_socket,server=y,suspend=n,address=*:5005 -jar app.jar` | With only a port, `address=5005`, JDWP listens on the loopback address only; `*:` listens on all interfaces. `suspend` defaults to `y`, which waits for a debugger before `main` |
| Go | `dlv exec ./app --headless --listen=:2345 --api-version=2 --accept-multiclient` | `--listen` defaults to `127.0.0.1:0`; `--headless` runs only the server, for JSON-RPC or DAP clients. Build with `-gcflags="all=-N -l"` so the compiler does not optimize away what you want to see, and put `dlv` in the debug image |

## Switching debugging on with Compose

Debugging changes the command and adds a port, nothing else. An override file, merged by the rules in [[compose-in-depth]], keeps that out of the main file. `/root/cdbg` on node1:

```yaml
# compose.yaml
services:
  api:
    image: node:24-alpine
    working_dir: /app
    volumes: ["./app.js:/app/app.js:ro"]
    command: ["node", "app.js"]
    ports: ["127.0.0.1:3000:3000"]
```

```yaml
# compose.debug.yaml
services:
  api:
    command: ["node", "--inspect=0.0.0.0:9229", "app.js"]
    ports: ["127.0.0.1:9229:9229"]
```

```console runnable
$ docker compose -f compose.yaml -f compose.debug.yaml config
name: cdbg
services:
  api:
    command:
      - node
      - --inspect=0.0.0.0:9229
      - app.js
    image: node:24-alpine
    networks:
      default: null
    ports:
      - mode: ingress
        host_ip: 127.0.0.1
        target: 3000
        published: "3000"
        protocol: tcp
      - mode: ingress
        host_ip: 127.0.0.1
        target: 9229
        published: "9229"
        protocol: tcp
    volumes:
      - type: bind
        source: /root/cdbg/app.js
        target: /app/app.js
        read_only: true
        bind: {}
    working_dir: /app
networks:
  default:
    name: cdbg_default
```

The merge **replaced** `command` and **added** to `ports`, exactly what a debug override needs. Run with both files, then with the main file alone:

```console runnable
$ docker compose -f compose.yaml -f compose.debug.yaml up -d
…
$ docker compose ps --format '{{.Name}} {{.Ports}}'
cdbg-api-1 127.0.0.1:3000->3000/tcp, 127.0.0.1:9229->9229/tcp
$ docker compose up -d
 Container cdbg-api-1 Recreate
 Container cdbg-api-1 Recreated
 Container cdbg-api-1 Starting
 Container cdbg-api-1 Started
$ docker compose ps --format '{{.Name}} {{.Ports}}'
cdbg-api-1 127.0.0.1:3000->3000/tcp
```

(the first `up`'s network and container progress lines left out). `docker compose up -d` without the second file sees a different configuration, recreates the container with the normal command and drops port 9229. Naming the file `compose.override.yaml` instead would make Compose merge it by itself: convenient on a laptop, and a surprise on any machine the file reaches. An explicit `-f` is safer.

## When there is no debugger: docker debug

A debugger answers "what is this code doing?". For "what is in this container?", a shell is the tool, and a slim or distroless image has none: `docker exec … sh` fails. [[debugging]] showed the ways around that with plain Docker: `docker cp`, and a tools container that joins the target's namespaces with `--pid container:…` and `--network container:…`.

Docker Desktop adds **`docker debug`** for this. Its reference describes it as a shell into any container or image, even one without a shell, that brings its own toolbox (`vim`, `nano`, `htop`, `curl` and more) without changing the image. Inside that shell it adds its own commands:

- `install` and `uninstall` add or remove packages from the Nix package collection to your toolbox, which is kept for later sessions;
- `entrypoint` prints, lints or runs the image's effective ENTRYPOINT and CMD;
- `builtins` lists these commands.

For an image or a stopped container, changes are discarded when the shell exits; for a running container, file changes are real and the container sees them. `/nix`, where the toolbox lives, is never visible to the container. Its options are `--shell` (`bash`, `fish`, `zsh` or `auto`), `-c` to run commands without an interactive session, and `--host` to debug on another daemon. It ships with Docker Desktop (see [[docker-desktop]]); the sandbox's Engine does not have it.

Use a debugger to see code run, `docker exec` when the image has the tools you need, and `docker debug` or a tools container when it does not.

```command
id: inspect-run
question: "Run `app.js` from `node:24-alpine` in the background, named `api`, with `/root/debug` mounted read-only at `/app` as the working directory, the inspector listening on every address of the container on port 9229, and only the host's loopback able to reach it."
accept:
  - docker run -d --name api -p 127.0.0.1:9229:9229 -v /root/debug:/app:ro -w /app node:24-alpine node --inspect=0.0.0.0:9229 app.js
pattern: '^docker run (?=(?:.* )?-d )(?=(?:.* )?--name api )(?=(?:.* )?-p 127\.0\.0\.1:9229:9229 )(?=(?:.* )?-v /root/debug:/app:ro )(?=(?:.* )?-w /app )(?:(?:-d|--name api|-p 127\.0\.0\.1:9229:9229|-v /root/debug:/app:ro|-w /app) ){5}node:24-alpine node --inspect=0\.0\.0\.0:9229 app\.js$'
placeholder: docker run …
```

## Practice

```task
id: debug-override
title: A debug switch for a Compose service
goal: |
  `~/lab/api` runs a Node service `api` with Compose. Without changing `compose.yaml`, write `compose.debug.yaml` next to it so that, run with both files:

  - the service starts Node's inspector, listening on every address of the container on port 9229
  - the inspector is published on the node's loopback only, port 9229
  - the app still answers on `localhost:3000`

  Then run the project with both files, and leave it running.
hints:
  - "Override `command` with `[\"node\", \"--inspect=0.0.0.0:9229\", \"app.js\"]`."
  - "`ports` in an override file are added to the main file's, so list only `127.0.0.1:9229:9229`."
  - "`docker compose -f compose.yaml -f compose.debug.yaml up -d` recreates the container."
setup: |
  docker compose -p api down -v >/dev/null 2>&1 || true
  rm -rf /home/learner/lab/api && mkdir -p /home/learner/lab/api && cd /home/learner/lab/api
  cat > app.js <<'EOF'
  const http = require("node:http");
  let hits = 0;
  http.createServer((req, res) => {
    hits++;
    const body = `hit ${hits} on ${req.url}\n`;
    res.end(body);
  }).listen(3000, () => console.log("listening on 3000"));
  EOF
  cat > compose.yaml <<'EOF'
  services:
    api:
      image: node:24-alpine
      working_dir: /app
      volumes: ["./app.js:/app/app.js:ro"]
      command: ["node", "app.js"]
      ports: ["127.0.0.1:3000:3000"]
  EOF
  docker pull -q node:24-alpine >/dev/null 2>&1
  docker compose up -d >/dev/null 2>&1
checks:
  - name: The inspector answers on localhost:9229 for /app/app.js
    run: curl -s --max-time 3 localhost:9229/json/list | jq -r '.[0].url'
    expect: file:///app/app.js
    within: 30
  - name: Port 9229 is published on 127.0.0.1 only
    run: docker inspect api-api-1 --format '{{range (index .HostConfig.PortBindings "9229/tcp")}}{{.HostIp}}:{{.HostPort}} {{end}}'
    expect: 127.0.0.1:9229
  - name: The app still answers on port 3000
    run: curl -s --max-time 3 localhost:3000
    match: 'hit [0-9]+ on /'
  - name: compose.yaml has no inspector in it
    run: grep -c inspect /home/learner/lab/api/compose.yaml || true
    expect: "0"
  - name: The override sets the inspector's command
    run: cd /home/learner/lab/api && docker compose -f compose.yaml -f compose.debug.yaml config --format json | jq -r '.services.api.command | join(" ")'
    match: 'node --inspect=0\.0\.0\.0(:9229)? app\.js'
solution: |
  cd /home/learner/lab/api
  cat > compose.debug.yaml <<'EOF'
  services:
    api:
      command: ["node", "--inspect=0.0.0.0:9229", "app.js"]
      ports: ["127.0.0.1:9229:9229"]
  EOF
  docker compose -f compose.yaml -f compose.debug.yaml up -d
```

```mistakes Common mistakes
- **Leaving the debug server on the container's 127.0.0.1.** A published port cannot reach it; listen on `0.0.0.0` inside.
- **Publishing a debug port on every interface.** Anyone who reaches it runs code in your process; use `127.0.0.1:`.
- **Connecting to Node's inspector by service name.** It refuses any Host header but `localhost` or an IP address, with a message about WebSockets.
- **Health-checking a debugpy port that waits for its client.** The probe becomes the client, and the program never starts.
- **Forgetting path mappings.** Breakpoints on local paths match nothing in the container.
- **Shipping the debug image or override.** Debugging belongs in a separate file or build target, never in what runs in production.
```
