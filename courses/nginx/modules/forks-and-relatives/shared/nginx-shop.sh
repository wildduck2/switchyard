# nginx's shop site as the Angie lesson writes it: static files, /api/ to app1 and app2, /healthz and /private/
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
upstream shop_app {
    zone shop_app 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}

server {
    listen 80;
    server_name shop.example.test;
    root /home/learner/lab/site;

    location / {
        try_files $uri $uri/ =404;
    }

    location /api/ {
        proxy_pass http://shop_app;
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
    }

    location = /healthz {
        default_type text/plain;
        return 200 "ok\n";
    }

    location /private/ {
        deny all;
    }
}
EOF
sudo nginx -s reload
