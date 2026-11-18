# The lab's HAProxy as the lessons set it up: ~/lab/hap/haproxy.cfg with the stats socket, logs on
# standard output, one frontend on 8280 and the back ends app1 and app2, started by nlab, and the
# ~/lab/hap/reload helper the lessons write
mkdir -p /home/learner/lab/hap
cat > /home/learner/lab/hap/haproxy.cfg <<'EOF'
global
    nbthread 2
    stats socket /home/learner/lab/hap/admin.sock mode 600 level admin
    stats timeout 2m
    log stdout format raw local0

defaults
    mode http
    log global
    option httplog
    option dontlognull
    timeout connect 5s
    timeout client 30s
    timeout server 30s

frontend web
    bind :8280
    default_backend be_app

backend be_app
    balance roundrobin
    server app1 127.0.0.1:8081
    server app2 127.0.0.1:8082
EOF
cat > /home/learner/lab/hap/reload <<'EOF'
#!/bin/sh
# Check ~/lab/hap/haproxy.cfg, reload nlab's HAProxy, and wait until the master reports the result
log=/var/lib/nlab/log/haproxy.log
n=$(grep -cE 'Loading success|Failed to load worker' "$log")
haproxy -c -f /home/learner/lab/hap/haproxy.cfg || exit 1
kill -USR2 "$(cat /var/lib/nlab/run/haproxy.pid)"
i=0
until [ "$(grep -cE 'Loading success|Failed to load worker' "$log")" -gt "$n" ] || [ $i -ge 40 ]; do
    i=$((i+1)); sleep 0.25
done
grep -E 'Loading success|Failed to load worker' "$log" | tail -n 1
EOF
chmod +x /home/learner/lab/hap/reload
nlab start haproxy /home/learner/lab/hap/haproxy.cfg > /dev/null
