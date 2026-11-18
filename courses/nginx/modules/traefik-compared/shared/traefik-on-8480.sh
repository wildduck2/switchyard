# Traefik's install configuration from "Traefik and its two configurations", with an empty routing folder,
# started by nlab: the entry points web on 8480, websecure on 8443 and traefik (the API) on 127.0.0.1:8488
rm -rf /home/learner/lab/traefik/dynamic
mkdir -p /home/learner/lab/traefik/dynamic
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
  filePath: /home/learner/lab/traefik/access.log
EOF
nlab start traefik /home/learner/lab/traefik/traefik.yml > /dev/null
