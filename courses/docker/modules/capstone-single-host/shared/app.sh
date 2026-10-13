# the API code from "Brief and scaffold" (only written when missing)
mkdir -p /home/learner/lab/m12/api && cd /home/learner/lab/m12
[ -f api/app.py ] || cat > api/app.py <<'EOF'
import json
import os
import signal
import socket
import sys
from http.server import BaseHTTPRequestHandler, HTTPServer

CACHE = (os.environ.get("REDIS_HOST", "cache"), 6379)
TOKEN_FILE = "/run/secrets/api_token"


def incr(key):
    with socket.create_connection(CACHE, timeout=2) as s:
        s.sendall(f"*2\r\n$4\r\nINCR\r\n${len(key)}\r\n{key}\r\n".encode())
        return int(s.recv(64).decode()[1:])


def secret_loaded():
    try:
        with open(TOKEN_FILE) as f:
            return bool(f.read().strip())
    except OSError:
        return False


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/healthz":
            code, body = 200, {"status": "ok", "secret_loaded": secret_loaded()}
        elif self.path == "/hits":
            try:
                code, body = 200, {"hits": incr("hits")}
            except OSError as e:
                code, body = 503, {"error": f"cache unavailable: {e}"}
        else:
            code, body = 404, {"error": "not found"}
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)


def stop(signum, frame):
    print("SIGTERM received, shutting down", flush=True)
    sys.exit(0)


signal.signal(signal.SIGTERM, stop)
print("api listening on :8000", flush=True)
HTTPServer(("0.0.0.0", 8000), Handler).serve_forever()
EOF
