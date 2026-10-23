# A loopback web server for one machine, so that a fetch over HTTP can be traced. Git ships
# git-http-backend, the CGI program that speaks the smart HTTP protocol; something has to run it for
# every request, and on a real host that something is Apache, nginx or lighttpd. Here it is the
# short Python program this setup writes as git-http.py, which hands every request to the backend
# and prints one line per request so the conversation can be read afterwards.
# TRACE_DIR is the working folder: it holds the adapter, its log, the repositories it serves under
# srv/, and a clone named work with one commit that has never been pushed.
# TRACE_PORT is the port the adapter listens on. A request carrying the X-Lab-Token header is
# treated as authenticated, which is what lets git-http-backend accept a push.
# yard.git carries main, topic and the tag v1; the dates and identities are fixed, so every object
# has the same name for everybody.
set -eu
: "${TRACE_DIR:=/home/learner/lab/protocols-and-negotiation/tracing}"
: "${TRACE_PORT:=8181}"

if [ ! -d "$TRACE_DIR" ]; then
  mkdir -p "$TRACE_DIR/srv"
  cd "$TRACE_DIR"
  export GIT_AUTHOR_NAME=Yard GIT_AUTHOR_EMAIL=yard@example.invalid
  export GIT_COMMITTER_NAME=Yard GIT_COMMITTER_EMAIL=yard@example.invalid
  git init -q -b main --bare srv/yard.git
  git init -q -b main seed
  cd seed
  n=1
  while [ "$n" -le 3 ]; do
    printf 'entry %s\n' "$n" >> log.md
    git add log.md
    GIT_AUTHOR_DATE="2026-09-01T07:0$n:00+00:00" GIT_COMMITTER_DATE="2026-09-01T07:0$n:00+00:00" \
      git commit -q -m "yard: entry $n"
    n=$((n + 1))
  done
  GIT_AUTHOR_DATE="2026-09-01T07:04:00+00:00" GIT_COMMITTER_DATE="2026-09-01T07:04:00+00:00" \
    git tag -a v1 -m "yard: release 1"
  git switch -q -c topic
  printf 'the topic\n' > topic.md
  git add topic.md
  GIT_AUTHOR_DATE="2026-09-01T07:05:00+00:00" GIT_COMMITTER_DATE="2026-09-01T07:05:00+00:00" \
    git commit -q -m "yard: the topic"
  git switch -q main
  git push -q ../srv/yard.git main topic v1
  cd "$TRACE_DIR"
  rm -rf seed

  cat > git-http.py <<'ADAPTER'
#!/usr/bin/env python3
# A web server for one machine: every request is handed to git-http-backend, the CGI program Git
# ships for the smart HTTP protocol, and one line per request is printed so that the exchange can
# be read next to a client-side trace.
import os
import subprocess
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BACKEND = "/usr/lib/git-core/git-http-backend"
ROOT = os.environ["GIT_PROJECT_ROOT"]
TOKEN = os.environ.get("LAB_TOKEN", "labtoken")


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    server_version = "yard-cgi"
    sys_version = ""

    def log_message(self, fmt, *args):
        pass  # the request line is printed below, without a timestamp

    def serve(self):
        path, _, query = self.path.partition("?")
        env = {
            "PATH": "/usr/bin:/bin",
            "GIT_PROJECT_ROOT": ROOT,
            "GIT_HTTP_EXPORT_ALL": "1",
            "REQUEST_METHOD": self.command,
            "PATH_INFO": path,
            "QUERY_STRING": query,
            "CONTENT_TYPE": self.headers.get("Content-Type", ""),
            "REMOTE_ADDR": self.client_address[0],
        }
        # the client's headers, the way CGI passes them: Git-Protocol becomes HTTP_GIT_PROTOCOL,
        # which is how a client asks for protocol version 2
        for name in ("Git-Protocol", "Accept", "Content-Encoding"):
            if self.headers.get(name):
                env["HTTP_" + name.upper().replace("-", "_")] = self.headers[name]
        # the token stands in for a password: with it the request is authenticated, and
        # git-http-backend will allow a push, because it has an account to name
        user = "-"
        if self.headers.get("X-Lab-Token") == TOKEN:
            env["REMOTE_USER"] = user = "baker"
        body = b""
        if self.headers.get("Content-Length"):
            body = self.rfile.read(int(self.headers["Content-Length"]))
        elif self.headers.get("Transfer-Encoding") == "chunked":
            while (size := int(self.rfile.readline(), 16)) > 0:
                body += self.rfile.read(size)
                self.rfile.readline()
            self.rfile.readline()
        done = subprocess.run([BACKEND], input=body, stdout=subprocess.PIPE, env=env)
        head, _, payload = done.stdout.partition(b"\r\n\r\n")
        code, reason, headers = 200, "OK", []
        for line in head.decode().split("\r\n"):
            key, _, value = line.partition(": ")
            if key.lower() == "status":
                code, _, reason = value.partition(" ")
                code = int(code)
            elif key:
                headers.append((key, value))
        print(self.command, self.path, "->", code, "user=" + user, flush=True)
        self.send_response_only(code, reason)
        for key, value in headers:
            self.send_header(key, value)
        self.send_header("Content-Length", str(len(payload)))
        self.end_headers()
        self.wfile.write(payload)

    do_GET = do_POST = serve


port = int(os.environ.get("LAB_PORT", "8181"))
ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
ADAPTER
fi

cd "$TRACE_DIR"
# the port, not a wait of so many seconds: a loaded machine takes longer to listen. Starting the
# adapter only when its own port is free leaves another lab's server alone
if ! ss -ltn "sport = :$TRACE_PORT" | tail -n +2 | grep -q .; then
  GIT_PROJECT_ROOT="$TRACE_DIR/srv" LAB_PORT="$TRACE_PORT" \
    python3 "$TRACE_DIR/git-http.py" > "$TRACE_DIR/http.log" 2>&1 &
  until ss -ltn "sport = :$TRACE_PORT" | tail -n +2 | grep -q .; do :; done
fi

if [ ! -d "$TRACE_DIR/work" ]; then
  export GIT_AUTHOR_NAME=Yard GIT_AUTHOR_EMAIL=yard@example.invalid
  export GIT_COMMITTER_NAME=Yard GIT_COMMITTER_EMAIL=yard@example.invalid
  # cloned through the directory and then pointed at the adapter, so that this setup makes no HTTP
  # request of its own and the request log starts empty
  git clone -q "$TRACE_DIR/srv/yard.git" "$TRACE_DIR/work"
  git -C "$TRACE_DIR/work" remote set-url origin "http://127.0.0.1:$TRACE_PORT/yard.git"
  # a branch of its own, so that a push over HTTP has something to carry
  cd "$TRACE_DIR/work"
  git switch -q -c extra
  printf 'the extra\n' > extra.md
  git add extra.md
  GIT_AUTHOR_DATE="2026-09-01T08:00:00+00:00" GIT_COMMITTER_DATE="2026-09-01T08:00:00+00:00" \
    git commit -q -m "yard: the extra"
  git switch -q main
  # and a commit on the server that work has never seen, so that a fetch has work to do. It is
  # pushed through the directory rather than the adapter, which keeps the log clean for the lesson
  cd "$TRACE_DIR"
  git clone -q srv/yard.git ahead
  cd ahead
  printf 'entry 4\n' >> log.md
  git add log.md
  GIT_AUTHOR_DATE="2026-09-01T08:05:00+00:00" GIT_COMMITTER_DATE="2026-09-01T08:05:00+00:00" \
    git commit -q -m "yard: entry 4"
  git push -q origin main
  cd "$TRACE_DIR"
  rm -rf ahead
fi
