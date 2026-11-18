# The "new" side of a canary: HAProxy on 8280 balancing app2 and app3, written to ~/lab/hap/new.cfg and
# (re)started by nlab, with no log and no stats socket; every answer it sends carries X-Side: new
mkdir -p /home/learner/lab/hap
cat > /home/learner/lab/hap/new.cfg <<'EOF'
global
    nbthread 2

defaults
    mode http
    timeout connect 5s
    timeout client 30s
    timeout server 30s

frontend web
    bind :8280
    default_backend be_new

backend be_new
    balance roundrobin
    http-response set-header X-Side new
    server app2 127.0.0.1:8082
    server app3 127.0.0.1:8083
EOF
nlab start haproxy /home/learner/lab/hap/new.cfg > /dev/null
