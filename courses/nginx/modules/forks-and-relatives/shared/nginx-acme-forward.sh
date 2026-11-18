# nginx on port 80 passes Pebble's challenge requests for shop.example.test to Angie's challenge port, 8682
sudo tee /etc/nginx/conf.d/shop.conf > /dev/null <<'EOF'
server {
    listen 80;
    server_name shop.example.test;

    location /.well-known/acme-challenge/ {
        proxy_pass http://127.0.0.1:8682;
        proxy_set_header Host $host;
    }
}
EOF
sudo nginx -s reload
