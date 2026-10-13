# the registry "secure" of the TLS lesson, on node1: kept while it answers, made again otherwise
mkdir -p /home/learner/lab/reg/tls /home/learner/lab/reg/auth
if ! curl -s --max-time 3 --cacert /home/learner/lab/reg/tls/ca.crt -u ci:ship-it-19 https://node1:5443/v2/ >/dev/null 2>&1; then
  docker rm -f secure >/dev/null 2>&1
  cd /home/learner/lab/reg/tls
  if [ ! -f ca.crt ] || [ ! -f ca.key ]; then
    openssl req -x509 -newkey rsa:2048 -nodes -days 30 -keyout ca.key -out ca.crt -subj '/CN=Lab Registry CA' 2>/dev/null
  fi
  openssl req -newkey rsa:2048 -nodes -keyout registry.key -out registry.csr -subj '/CN=node1' 2>/dev/null
  printf 'subjectAltName=DNS:node1,DNS:localhost\n' > san.ext
  openssl x509 -req -in registry.csr -CA ca.crt -CAkey ca.key -CAcreateserial -days 30 -out registry.crt -extfile san.ext 2>/dev/null
  htpasswd -Bbn ci ship-it-19 > /home/learner/lab/reg/auth/htpasswd
  docker run -d --name secure --restart unless-stopped -p 5443:5000 \
    -v /home/learner/lab/reg/tls:/certs:ro -v /home/learner/lab/reg/auth:/auth:ro \
    -e REGISTRY_HTTP_TLS_CERTIFICATE=/certs/registry.crt -e REGISTRY_HTTP_TLS_KEY=/certs/registry.key \
    -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd \
    -e REGISTRY_LOG_LEVEL=info registry:3 >/dev/null
  for i in 1 2 3 4 5 6 7 8; do curl -s --max-time 2 --cacert ca.crt https://node1:5443/v2/ >/dev/null && break; sleep 1; done
  cd - >/dev/null
fi
