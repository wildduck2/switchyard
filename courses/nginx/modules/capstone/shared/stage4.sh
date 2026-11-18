# Stage 4, caching and rate limits: the cache, the two limits, and the API location that uses them
sudo tee /etc/nginx/conf.d/30-cache.conf > /dev/null <<'EOF'
# The API's response cache: keys in 10 MB of shared memory, at most 100 MB on disk
proxy_cache_path /var/cache/nginx/api levels=1:2 keys_zone=api_cache:10m
                 max_size=100m inactive=1h use_temp_path=off;
EOF
sudo tee /etc/nginx/conf.d/40-limits.conf > /dev/null <<'EOF'
# Per-client limits: 10 requests a second, and 10 requests at once
limit_req_zone  $binary_remote_addr zone=api_rate:10m rate=10r/s;
limit_conn_zone $binary_remote_addr zone=per_client:10m;
limit_req_status  429;
limit_conn_status 429;
EOF
sudo tee /etc/nginx/front.d/api.conf > /dev/null <<'EOF'
# The API: limited per client, cached when the back end allows it,
# app1 and app2 in turn, app3 when both are out
location /api/ {
    limit_req  zone=api_rate burst=20 nodelay;
    limit_conn per_client 10;

    proxy_cache           api_cache;
    proxy_cache_key       $scheme://$host$request_uri;
    proxy_cache_use_stale error timeout updating http_500 http_502 http_503 http_504;
    add_header X-Cache $upstream_cache_status always;

    proxy_pass http://api/;
    include    snippets/proxy.conf;
}
EOF
