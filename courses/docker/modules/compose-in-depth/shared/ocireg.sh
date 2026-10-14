docker rm -f -v regtls >/dev/null 2>&1
rm -rf /home/learner/lab/cid/regtls ~/.cache/docker-compose && mkdir -p /home/learner/lab/cid/regtls && cd /home/learner/lab/cid/regtls
openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout ca.key -out ca.crt -subj '/CN=Lab Registry CA' 2>/dev/null
openssl req -newkey rsa:2048 -nodes -keyout registry.key -out registry.csr -subj '/CN=localhost' 2>/dev/null
printf 'subjectAltName=DNS:localhost\n' > san.ext
openssl x509 -req -in registry.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -out registry.crt -extfile san.ext 2>/dev/null
htpasswd -Bbn dev lab-pass-7 > htpasswd
docker run -d --name regtls -p 5443:5000 -v /home/learner/lab/cid/regtls:/certs:ro -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/registry.crt -e REGISTRY_HTTP_TLS_KEY=/certs/registry.key -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/certs/htpasswd registry:3 >/dev/null
sudo mkdir -p /etc/docker/certs.d/localhost:5443 && sudo cp ca.crt /etc/docker/certs.d/localhost:5443/ca.crt
for i in $(seq 40); do curl -s --cacert ca.crt https://localhost:5443/v2/ >/dev/null && break; sleep 0.5; done
docker logout localhost:5443 >/dev/null 2>&1
cd /
