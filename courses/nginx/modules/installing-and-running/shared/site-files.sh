# The private nginx of this module's lessons: ~/lab/site, run by the learner on 127.0.0.1:8092.
# Every relative path in its configuration is under that prefix, and it names its own pid file,
# error log, access log and temporary folders, since the ones nginx.org's package compiled in
# belong to root and to the nginx user. Writing the same files again changes nothing.
d=/home/learner/lab/site
mkdir -p $d/logs $d/temp $d/html
echo site >$d/html/index.html
cat >$d/nginx.conf <<'EOF'
# a private nginx: every relative path is under the prefix, ~/lab/site
worker_processes  1;
pid        logs/nginx.pid;
error_log  logs/error.log notice;

events {
    worker_connections  64;
}

http {
    include       /etc/nginx/mime.types;
    default_type  application/octet-stream;
    access_log    logs/access.log;

    client_body_temp_path  temp/client_body;
    proxy_temp_path        temp/proxy;
    fastcgi_temp_path      temp/fastcgi;
    uwsgi_temp_path        temp/uwsgi;
    scgi_temp_path         temp/scgi;

    server {
        listen  127.0.0.1:8092;
        root    html;
    }
}
EOF
