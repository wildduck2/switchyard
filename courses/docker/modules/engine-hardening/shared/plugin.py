#!/usr/bin/env python3
"""An authorization plugin: dockerd asks it about every API request, and every
response. The rules are in policy.py, read again for each request, so an edit
applies at once."""
import base64, json, os, re, socketserver
from http.server import BaseHTTPRequestHandler

SOCK = "/run/docker/plugins/no-privileged.sock"
POLICY = os.path.join(os.path.dirname(os.path.abspath(__file__)), "policy.py")


def check(req):
    method = req.get("RequestMethod")
    if not method:
        return "empty request"
    # /v1.56/containers/create?name=web is /containers/create to the policy
    path = re.sub(r"^/v[0-9.]+", "", req.get("RequestUri", "").split("?")[0])
    raw = req.get("RequestBody")
    body = json.loads(base64.b64decode(raw)) if raw else {}
    scope = {}
    with open(POLICY) as f:
        exec(f.read(), scope)
    return scope["decide"](method, path, body if isinstance(body, dict) else {})


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        length = int(self.headers.get("Content-Length", 0))
        req = json.loads(self.rfile.read(length) or b"{}")
        if self.path == "/Plugin.Activate":
            res = {"Implements": ["authz"]}
        elif self.path == "/AuthZPlugin.AuthZReq":
            try:
                reason = check(req)
            except Exception as e:
                # fail closed: a policy that breaks refuses, rather than allows
                reason = f"policy error: {e!r}"
            uri = req.get("RequestUri", "").split("?")[0]
            verdict = f"denied: {reason}" if reason else "allowed"
            print(req.get("RequestMethod"), uri, verdict, flush=True)
            res = {"Allow": reason is None, "Msg": reason or ""}
        else:
            # AuthZPlugin.AuthZRes: every response may go back
            res = {"Allow": True}
        out = json.dumps(res).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(out)))
        self.end_headers()
        self.wfile.write(out)

    def log_message(self, *args):
        pass


class Server(socketserver.UnixStreamServer):
    def get_request(self):
        conn, _ = super().get_request()
        return conn, ("local", 0)


os.makedirs(os.path.dirname(SOCK), exist_ok=True)
if os.path.exists(SOCK):
    os.unlink(SOCK)
Server(SOCK, Handler).serve_forever()
