# Stage 5, logs and metrics: the JSON access log, the request ID, stub_status and the exporter
sudo tee /etc/nginx/conf.d/50-logs.conf > /dev/null <<'EOF'
# One JSON object per request; upstream values in quotes, since they can be empty or lists
log_format front escape=json
    '{"msec":$msec,"request_id":"$request_id","host":"$host",'
    '"method":"$request_method","uri":"$request_uri","protocol":"$server_protocol",'
    '"status":$status,"bytes":$body_bytes_sent,"request_time":$request_time,'
    '"upstream_addr":"$upstream_addr","upstream_status":"$upstream_status",'
    '"upstream_connect_time":"$upstream_connect_time",'
    '"upstream_header_time":"$upstream_header_time",'
    '"upstream_response_time":"$upstream_response_time",'
    '"cache":"$upstream_cache_status","limit_req":"$limit_req_status",'
    '"limit_conn":"$limit_conn_status","agent":"$http_user_agent"}';
EOF
sudo tee /etc/nginx/front.d/log.conf > /dev/null <<'EOF'
# The HTTPS server logs in JSON, to its own file
access_log /var/log/nginx/front.log front;
EOF
sudo tee /etc/nginx/front.d/request-id.conf > /dev/null <<'EOF'
# Every answer names its request, so a user's report finds its log line
add_header X-Request-ID $request_id always;
EOF
sudo tee /etc/nginx/conf.d/70-status.conf > /dev/null <<'EOF'
# nginx's counters, for the exporter on this machine only
server {
    listen 127.0.0.1:8080;
    access_log off;

    location = /stub_status {
        stub_status;
        allow 127.0.0.1;
        deny  all;
    }
}
EOF
ss -Hltn '( sport = :9113 )' | grep -q . || setsid -f prometheus-nginx-exporter --nginx.scrape-uri=http://127.0.0.1:8080/stub_status --web.listen-address=127.0.0.1:9113 > /home/learner/lab/exporter.log 2>&1
i=0; until curl -sS -m 2 -o /dev/null http://127.0.0.1:9113/metrics 2>/dev/null || [ $i -ge 40 ]; do i=$((i+1)); sleep 0.25; done
