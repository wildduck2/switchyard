# The shop's back ends as an Angie upstream in a zone, so that the status API lists them
cat > /home/learner/lab/angie/http.d/upstream.conf <<'EOF'
upstream shop_app {
    zone shop_app 64k;
    server 127.0.0.1:8081;
    server 127.0.0.1:8082;
}
EOF
