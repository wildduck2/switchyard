# A machine with two bare repositories and the glue a web server needs to serve them: Git ships
# git-http-backend, a CGI program that speaks the smart HTTP protocol, and something has to run it
# for every request. On a real host that something is Apache, nginx or lighttpd; here it is a short
# Python program, git-http.py, written into the learner's working folder by this setup.
# HTTP_DIR is that working folder. It holds the adapter, its log and its pid file, so a reset takes
# the server with it. The repositories are /srv/git/<the last part of HTTP_DIR>, owned by the
# learner, and yard.git in there carries main, specials and the tag v1; attic.git carries one
# commit. yard.git keeps reflogs, which a bare repository does not do by default, so that the
# lesson can show which account a push was recorded under.
# HTTP_SHAPE decides what is running:
#   stopped   nothing is listening
#   running   the adapter is up on HTTP_PORT and exports every repository under the project root
#   noexport  the adapter is up with no GIT_HTTP_EXPORT_ALL and no marker files, so every
#             repository is refused until it is marked as exportable
#   topush    the adapter is up as in running, and the folder also holds work, a clone made over it
#             carrying one commit that has not been pushed
# HTTP_PORT is the port the adapter listens on, 8080 unless a task asks for another. Python's
# HTTP server sets SO_REUSEADDR for itself, so a restart on the same port never has to wait.
# The token in LAB_TOKEN stands in for a password: a request carrying it is treated as
# authenticated, which is what lets git-http-backend accept a push. The dates and the identities of
# the commits are fixed, so every commit has the same hash for everybody. An existing working
# folder is left alone, so pressing the setup button twice cannot rebuild a server under a solution.
set -eu
: "${HTTP_DIR:=/home/learner/lab/hosting-and-transports/http}"
: "${HTTP_SHAPE:=stopped}"
: "${HTTP_PORT:=8080}"
SRV="/srv/git/$(basename "$HTTP_DIR")"
if [ -d "$HTTP_DIR" ]; then
  exit 0
fi

# an adapter another lesson left running answers for repositories this one has replaced. The node
# runs no other Python program, so the process name is enough to find it
pkill -x python3 || true

sudo mkdir -p /srv/git
sudo rm -rf "$SRV"
sudo mkdir -p "$SRV"
sudo chown learner:learner "$SRV"
git init -q --bare -b main "$SRV/yard.git"
git init -q --bare -b main "$SRV/attic.git"
# a bare repository keeps no reflogs unless it is told to, and the lesson reads the one a push leaves
git -C "$SRV/yard.git" config set core.logAllRefUpdates true

mkdir -p "$HTTP_DIR"
cd "$HTTP_DIR"
git init -q -b main seed
git -C seed config set --local user.name 'Day Baker'
git -C seed config set --local user.email day@example.com
cd "$HTTP_DIR/seed"

printf 'The yard opens at five.\n' > yard.md
git add yard.md
GIT_AUTHOR_DATE='2026-09-20T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-20T07:00:00+00:00' \
  git commit -q -m 'Start the yard book'

printf 'Deck oven: 40 minutes\n' > oven.md
git add oven.md
GIT_AUTHOR_DATE='2026-09-21T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-21T07:00:00+00:00' \
  git commit -q -m 'Add the oven list'
GIT_COMMITTER_DATE='2026-09-21T07:05:00+00:00' git tag -a v1 -m 'First full week'

printf 'The yard opens at five.\nThe gate is locked at nine.\n' > yard.md
GIT_AUTHOR_DATE='2026-09-22T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-22T07:00:00+00:00' \
  git commit -q -a -m 'Note the gate hour'

git switch -q -c specials
printf 'Monday: rye\n' > specials.md
git add specials.md
GIT_AUTHOR_DATE='2026-09-23T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-23T07:00:00+00:00' \
  git commit -q -m 'Start the specials board'
git switch -q main

git push -q "$SRV/yard.git" main specials v1

printf 'The old books are in the attic.\n' > attic.md
git add attic.md
GIT_AUTHOR_DATE='2026-09-19T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-19T07:00:00+00:00' \
  git commit -q -m 'Note where the old books are'
git push -q "$SRV/attic.git" main

cd "$HTTP_DIR"
rm -rf seed
# the reflog the seeding left behind is this setup's, not the learner's: the lesson reads the one a
# push over HTTP writes
rm -f "$SRV/yard.git/logs/refs/heads/main" "$SRV/yard.git/logs/HEAD"
# the marker files git-http-backend goes by when it has no GIT_HTTP_EXPORT_ALL
rm -f "$SRV/yard.git/git-daemon-export-ok" "$SRV/attic.git/git-daemon-export-ok"

cat > "$HTTP_DIR/git-http.py" <<'ADAPTER'
#!/usr/bin/env python3
# A web server for one machine: every request is handed to git-http-backend, the CGI program Git
# ships for the smart HTTP protocol. A real host runs that same program behind Apache or nginx; this
# stands in for one, and prints a line per request so the conversation can be read.
import os
import subprocess
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

BACKEND = "/usr/lib/git-core/git-http-backend"
ROOT = os.environ["GIT_PROJECT_ROOT"]
EXPORT_ALL = os.environ.get("GIT_HTTP_EXPORT_ALL", "")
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
            "REQUEST_METHOD": self.command,
            "PATH_INFO": path,
            "QUERY_STRING": query,
            "CONTENT_TYPE": self.headers.get("Content-Type", ""),
            "REMOTE_ADDR": self.client_address[0],
        }
        if EXPORT_ALL:
            env["GIT_HTTP_EXPORT_ALL"] = EXPORT_ALL
        # the client's headers, the way CGI passes them: Git-Protocol becomes HTTP_GIT_PROTOCOL,
        # which is how a client asks for protocol version 2
        for name in ("Git-Protocol", "Accept", "Content-Encoding"):
            if self.headers.get(name):
                env["HTTP_" + name.upper().replace("-", "_")] = self.headers[name]
        # the token stands in for a password. With it the request is authenticated, and
        # git-http-backend allows a push, because it has an account to name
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


port = int(os.environ.get("LAB_PORT", "8080"))
ThreadingHTTPServer(("127.0.0.1", port), Handler).serve_forever()
ADAPTER

if [ "$HTTP_SHAPE" = stopped ]; then
  exit 0
fi

if [ "$HTTP_SHAPE" = noexport ]; then
  GIT_PROJECT_ROOT="$SRV" LAB_PORT="$HTTP_PORT" \
    python3 "$HTTP_DIR/git-http.py" > "$HTTP_DIR/http.log" 2>&1 &
else
  GIT_PROJECT_ROOT="$SRV" GIT_HTTP_EXPORT_ALL=1 LAB_PORT="$HTTP_PORT" \
    python3 "$HTTP_DIR/git-http.py" > "$HTTP_DIR/http.log" 2>&1 &
fi
# the port, not a wait of so many seconds: a loaded machine takes longer to listen. The filter asks
# about this exact port, so a listener on a port whose number merely starts the same cannot answer
# for it
until ss -ltn "sport = :$HTTP_PORT" | tail -n +2 | grep -q .; do :; done

if [ "$HTTP_SHAPE" = topush ]; then
  # a clone made the way a learner would make it, over the server this setup just started, with one
  # commit in it that has never left the machine
  git clone -q "http://127.0.0.1:$HTTP_PORT/yard.git" "$HTTP_DIR/work"
  git -C "$HTTP_DIR/work" config set --local user.name 'Day Baker'
  git -C "$HTTP_DIR/work" config set --local user.email day@example.com
  printf 'Compost goes out on Thursday.\n' >> "$HTTP_DIR/work/yard.md"
  GIT_AUTHOR_DATE='2026-09-24T07:00:00+00:00' GIT_COMMITTER_DATE='2026-09-24T07:00:00+00:00' \
    git -C "$HTTP_DIR/work" commit -q -a -m 'Note the compost day'
fi
