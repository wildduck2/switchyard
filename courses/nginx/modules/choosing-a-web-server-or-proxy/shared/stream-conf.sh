# nginx.conf includes /etc/nginx/stream.conf at its end, outside http; the file gets an empty stream block if it is missing
grep -q '^include /etc/nginx/stream.conf;$' /etc/nginx/nginx.conf || echo 'include /etc/nginx/stream.conf;' | sudo tee -a /etc/nginx/nginx.conf > /dev/null
[ -f /etc/nginx/stream.conf ] || printf 'stream {\n}\n' | sudo tee /etc/nginx/stream.conf > /dev/null
