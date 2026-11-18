# Stage 3, routes and failover: the upstream group, the proxy settings, /api/, /account/, and the health script
sudo tee /etc/nginx/conf.d/20-upstreams.conf > /dev/null <<'EOF'
# written by /home/learner/lab/health.sh: change the script, not this file
upstream api {
    zone api 64k;
    server 127.0.0.1:8081 max_fails=1 fail_timeout=10s;
    server 127.0.0.1:8082 max_fails=1 fail_timeout=10s;
    server 127.0.0.1:8083 backup;
}
EOF
sudo tee /etc/nginx/snippets/proxy.conf > /dev/null <<'EOF'
# What every proxied location sends, how long it waits, and when it tries the next server
proxy_set_header Host              $host;
proxy_set_header X-Real-IP         $remote_addr;
proxy_set_header X-Forwarded-For   $proxy_add_x_forwarded_for;
proxy_set_header X-Forwarded-Proto $scheme;

proxy_connect_timeout 2s;
proxy_send_timeout    5s;
proxy_read_timeout    5s;

proxy_next_upstream         error timeout http_502 http_503 http_504;
proxy_next_upstream_tries   3;
proxy_next_upstream_timeout 10s;
EOF
sudo tee /etc/nginx/front.d/api.conf > /dev/null <<'EOF'
# The API: app1 and app2 in turn, app3 when both are out
location /api/ {
    proxy_pass http://api/;
    include    snippets/proxy.conf;
}
EOF
sudo tee /etc/nginx/front.d/account.conf > /dev/null <<'EOF'
# The account pages: every URL under /account/ runs one PHP front controller
location /account/ {
    include       fastcgi_params;
    fastcgi_param SCRIPT_FILENAME /srv/php/index.php;
    fastcgi_pass  unix:/run/php/php-fpm.sock;
}
EOF
cat > /home/learner/lab/health.sh <<'EOF'
# health.sh: one pass of an active health check for the upstream group "api".
# Asks each server's /health, rewrites 20-upstreams.conf with "down" on the
# servers that failed, and reloads nginx only when the file changed. When
# every server fails it marks none down: better to keep trying than to answer 502.
out=/etc/nginx/conf.d/20-upstreams.conf
new=$(mktemp); old=$(mktemp)
up=0; states=""
for port in 8081 8082 8083; do
    if curl -fsS -m 2 -o /dev/null "http://127.0.0.1:$port/health" 2>/dev/null; then
        states="$states $port:up"; up=$((up + 1))
    else
        states="$states $port:down"
    fi
done
{
    echo "# written by /home/learner/lab/health.sh: change the script, not this file"
    echo "upstream api {"
    echo "    zone api 64k;"
    for s in $states; do
        port=${s%:*}; state=${s#*:}
        if [ "$port" = 8083 ]; then opts="backup"; else opts="max_fails=1 fail_timeout=10s"; fi
        if [ "$state" = down ] && [ "$up" -gt 0 ]; then opts="$opts down"; fi
        echo "    server 127.0.0.1:$port $opts;"
    done
    echo "}"
} > "$new"
if cmp -s "$new" "$out"; then
    :
else
    sudo cp "$out" "$old"
    sudo install -m 644 "$new" "$out"
    if sudo nginx -t -q; then
        sudo nginx -s reload
        echo "reloaded: $(grep -c ' down;' "$out") of 3 down"
    else
        sudo install -m 644 "$old" "$out"
        echo "nginx -t failed; the previous group stays" >&2
    fi
fi
rm -f "$new" "$old"
EOF
