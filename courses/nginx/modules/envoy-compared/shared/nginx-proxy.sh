# nginx's side of "The same proxy on both": api.example.test on port 80, /healthz answered by nginx,
# everything else to app1 and app2 with passive checks, retries on the other server, a 2 s timeout
# and an X-Proxy header
sudo tee /etc/nginx/conf.d/proxy.conf > /dev/null <<'EOF'
upstream apps {
    zone apps 64k;
    server 127.0.0.1:8081 max_fails=3 fail_timeout=30s;
    server 127.0.0.1:8082 max_fails=3 fail_timeout=30s;
}
server {
    listen 80;
    server_name api.example.test;
    add_header X-Proxy nginx always;

    location = /healthz {
        default_type text/plain;
        return 200 "ok\n";
    }
    location / {
        proxy_pass http://apps;
        proxy_connect_timeout 1s;
        proxy_read_timeout 2s;
        proxy_next_upstream error timeout http_502 http_503 http_504;
        proxy_next_upstream_tries 2;
        proxy_next_upstream_timeout 2s;
    }
}
EOF
sudo nginx -t -q && sudo nginx -s reload
i=0; until curl -sS -m 2 -o /dev/null -D - http://api.example.test/healthz 2>/dev/null | grep -qi '^x-proxy: nginx' || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
