# Stage 1, the skeleton: the site, three back ends, PHP-FPM, the smoke test, the layout, and a plain-HTTP server
sudo rm -f /etc/nginx/conf.d/default.conf
sudo mkdir -p /etc/nginx/snippets /etc/nginx/front.d
mkdir -p /home/learner/lab/site/assets
cat > /home/learner/lab/site/index.html <<'EOF'
<html lang="en">
<head>
<meta charset="utf-8">
<title>www.example.test</title>
<link rel="stylesheet" href="/assets/app.css">
</head>
<body>
<h1>The front door</h1>
<p>This page is a static file in /home/learner/lab/site, served by nginx itself.</p>
<p>The API lives under /api/ and is answered by app1 and app2 in turn, with app3 as a backup.</p>
<p>The account pages under /account/ are answered by PHP-FPM through one front controller.</p>
<p>The page is longer than the smallest size worth compressing, so nginx sends it gzip-compressed to a client that accepts gzip.</p>
</body>
</html>
EOF
printf 'body { font-family: sans-serif; margin: 2em; }\nh1 { color: #234; }\n' > /home/learner/lab/site/assets/app.css
nlab backends 3 > /dev/null
nlab php > /dev/null
cat > /home/learner/lab/smoke.sh <<'EOF'
# smoke.sh: the front door's requirements as checks, one line each, PASS or FAIL
root=/home/learner/lab/pebble-root.pem
site=https://www.example.test
check() {
    if [ "$2" = "$3" ]; then echo "PASS $1"; else echo "FAIL $1: got \"$2\", want \"$3\""; fi
}
get() { curl -sS -m 10 --cacert "$root" "$@" 2>/dev/null; }
check "R1 http redirects to https" "$(curl -sS -m 10 -o /dev/null -w '%{http_code} %{redirect_url}' http://www.example.test/x 2>/dev/null)" "308 https://www.example.test/x"
check "R1 https, trusted" "$(get -o /dev/null -w '%{http_code}' "$site/healthz")" "200"
check "R1 hsts" "$(get -D - -o /dev/null "$site/" | tr -d '\r' | grep -ci '^strict-transport-security: max-age=')" "1"
check "R2 http/3" "$(timeout 10 openssl s_client -quic -alpn h3 -connect www.example.test:443 < /dev/null 2>/dev/null | grep -c '^ALPN protocol: h3')" "1"
check "R3 assets kept a year" "$(get -D - -o /dev/null "$site/assets/app.css" | tr -d '\r' | grep -i '^cache-control:' | tr 'A-Z' 'a-z')" "cache-control: max-age=31536000"
check "R3 pages compressed" "$(get -H 'Accept-Encoding: gzip' -D - -o /dev/null "$site/" | tr -d '\r' | grep -i '^content-encoding:' | tr 'A-Z' 'a-z')" "content-encoding: gzip"
check "R4 api through the group" "$(get "$site/api/" | jq -r .app 2>/dev/null | cut -c1-3)" "app"
check "R5 account through php-fpm" "$(get "$site/account/" | jq -r .app 2>/dev/null)" "php"
check "R6 api cache hits" "$(get -o /dev/null "$site/api/cache?max_age=60"; get -D - -o /dev/null "$site/api/cache?max_age=60" | tr -d '\r' | grep -i '^x-cache:' | tr 'A-Z' 'a-z')" "x-cache: hit"
check "R8 json access log" "$(tail -n 1 /var/log/nginx/front.log 2>/dev/null | jq -r 'has("status") and has("upstream_addr") and has("cache")' 2>/dev/null)" "true"
check "R8 metrics" "$(curl -sS -m 10 http://127.0.0.1:9113/metrics 2>/dev/null | grep -c '^nginx_up 1$')" "1"
EOF
sudo tee /etc/nginx/front.d/static.conf > /dev/null <<'EOF'
# The site: pages are revalidated on every visit, assets are kept for a year
location / {
    try_files $uri $uri/ =404;
    expires epoch;
}

location /assets/ {
    expires 1y;
}
EOF
sudo tee /etc/nginx/front.d/healthz.conf > /dev/null <<'EOF'
# The front door's own health page, for whatever balances in front of it
location = /healthz {
    access_log   off;
    default_type text/plain;
    return 200 "ok\n";
}
EOF
sudo tee /etc/nginx/conf.d/60-front.conf > /dev/null <<'EOF'
# The front door for www.example.test. Stage 1: plain HTTP, the site and the health page.
server {
    listen 80;
    server_name www.example.test;
    server_tokens off;

    gzip       on;
    gzip_vary  on;
    gzip_types text/css application/javascript application/json image/svg+xml;

    root /home/learner/lab/site;

    include front.d/*.conf;
}
EOF
