# The lab Angie's main file, ~/lab/angie/angie.conf, which includes ~/lab/angie/http.d/*.conf; Angie's
# temporary and log folders given back to the learner, in case a root test of nginx's files took them
sudo chown -R learner:learner /var/cache/angie /var/log/angie
mkdir -p /home/learner/lab/angie/http.d
cat > /home/learner/lab/angie/angie.conf <<'EOF'
worker_processes 2;
error_log /var/log/angie/error.log notice;

events {
    worker_connections 1024;
}

http {
    include /etc/angie/mime.types;
    default_type application/octet-stream;
    access_log /var/log/angie/access.log;
    sendfile on;
    keepalive_timeout 65;

    include /home/learner/lab/angie/http.d/*.conf;
}
EOF
