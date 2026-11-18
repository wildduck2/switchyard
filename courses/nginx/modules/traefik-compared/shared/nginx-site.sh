# nginx's side of "The same routes on both": api.example.test redirected from 80 to 443, where /api/ is rate limited
# and stripped, /admin asks for a password and / is split 90/10 between two upstream groups
sudo tee /etc/nginx/conf.d/site.conf > /dev/null <<'EOF'
upstream api {
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}
upstream canary {
    server 127.0.0.1:8083;
}
split_clients $request_id $site_pool {
    10%     canary;
    *       api;
}
limit_req_zone $binary_remote_addr zone=perip:10m rate=5r/s;

server {
    listen 80;
    server_name api.example.test;
    return 301 https://$host$request_uri;
}
server {
    listen 443 ssl;
    server_name api.example.test;

    ssl_certificate     /home/learner/lab/certs/api.example.test.crt;
    ssl_certificate_key /home/learner/lab/certs/api.example.test.key;

    proxy_set_header Host $host;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto $scheme;

    location /api/ {
        limit_req zone=perip burst=10 nodelay;
        limit_req_status 429;
        proxy_pass http://api/;
    }
    location /admin {
        auth_basic "admin";
        auth_basic_user_file /home/learner/lab/admin.htpasswd;
        proxy_pass http://api;
    }
    location / {
        proxy_pass http://$site_pool;
    }
}
EOF
sudo nginx -t && sudo nginx -s reload
