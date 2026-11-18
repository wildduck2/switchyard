# Traefik's install configuration from "TLS, ACME and observability": the entry points and API of the first lesson,
# a JSON access log, Prometheus metrics and an ACME resolver for the lab's Pebble. It keeps the routing folder and
# starts Traefik again with no acme.json, since an account made with an earlier Pebble is unknown to a new one.
mkdir -p /home/learner/lab/traefik/dynamic
rm -f /home/learner/lab/traefik/acme.json
cat > /home/learner/lab/traefik/traefik.yml <<'EOF'
global:
  checkNewVersion: false
  sendAnonymousUsage: false
entryPoints:
  web:
    address: ":8480"
  websecure:
    address: ":8443"
  traefik:
    address: "127.0.0.1:8488"
api:
  insecure: true
providers:
  file:
    directory: /home/learner/lab/traefik/dynamic
log:
  level: INFO
accessLog:
  filePath: /home/learner/lab/traefik/access.json
  format: json
metrics:
  prometheus: {}
certificatesResolvers:
  pebble:
    acme:
      email: admin@example.test
      caServer: https://localhost:14000/dir
      caCertificates:
        - /etc/nlab/pebble/pebble.minica.pem
      storage: /home/learner/lab/traefik/acme.json
      keyType: EC256
      httpChallenge:
        entryPoint: web
EOF
nlab start traefik /home/learner/lab/traefik/traefik.yml > /dev/null
