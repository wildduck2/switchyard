# Angie's status API on the default server of port 8680, kept to 127.0.0.1
cat > /home/learner/lab/angie/http.d/status.conf <<'EOF'
server {
    listen 8680 default_server;

    location /status/ {
        api /status/;
        allow 127.0.0.1;
        deny all;
    }

    location / {
        return 404;
    }
}
EOF
