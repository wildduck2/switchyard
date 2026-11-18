# Stage 2, TLS: Pebble and its root, the ACME module, TLS settings, security headers, HTTPS and HTTP/3
ss -Hltn '( sport = :14000 )' | grep -q . || nlab acme > /dev/null
curl -sS -m 10 --cacert /etc/nlab/pebble/pebble.minica.pem -o /home/learner/lab/pebble-root.pem https://localhost:15000/roots/0
grep -q 'ngx_http_acme_module' /etc/nginx/nginx.conf || sudo sed -i '1i load_module modules/ngx_http_acme_module.so;' /etc/nginx/nginx.conf
sudo tee /etc/nginx/conf.d/10-acme.conf > /dev/null <<'EOF'
# Certificates from the lab's ACME CA, Pebble
resolver 127.0.0.1:8053;

acme_issuer pebble {
    uri                     https://localhost:14000/dir;
    ssl_trusted_certificate /etc/nlab/pebble/pebble.minica.pem;
    profile                 default;
    accept_terms_of_service;
}

acme_shared_zone zone=ngx_acme_shared:1M;
EOF
sudo tee /etc/nginx/snippets/tls.conf > /dev/null <<'EOF'
# TLS settings for every HTTPS server
ssl_protocols       TLSv1.2 TLSv1.3;
ssl_session_cache   shared:SSL:10m;
ssl_session_timeout 1h;
ssl_session_tickets off;
EOF
sudo tee /etc/nginx/snippets/security-headers.conf > /dev/null <<'EOF'
# Headers for every HTTPS response, error pages included
add_header Strict-Transport-Security "max-age=63072000" always;
add_header X-Content-Type-Options    nosniff always;
add_header Referrer-Policy           strict-origin-when-cross-origin always;
EOF
sudo tee /etc/nginx/conf.d/60-front.conf > /dev/null <<'EOF'
# The front door for www.example.test: port 80 only redirects, 443 serves over TCP and QUIC
server {
    listen 80;
    server_name www.example.test;
    server_tokens off;
    return 308 https://$host$request_uri;
}

server {
    listen 443 quic reuseport;
    listen 443 ssl;
    http2 on;
    server_name www.example.test;
    server_tokens off;

    acme_certificate      pebble;
    ssl_certificate       $acme_certificate;
    ssl_certificate_key   $acme_certificate_key;
    ssl_certificate_cache max=2;
    include snippets/tls.conf;

    add_header_inherit merge;
    include snippets/security-headers.conf;
    add_header Alt-Svc 'h3=":443"; ma=86400' always;

    gzip       on;
    gzip_vary  on;
    gzip_types text/css application/javascript application/json image/svg+xml;

    root /home/learner/lab/site;

    include front.d/*.conf;
}
EOF
