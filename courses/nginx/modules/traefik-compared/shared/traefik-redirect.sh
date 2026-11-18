# Traefik's install configuration from "The same routes on both": the first lesson's, with every request on the web
# entry point (8480) redirected to websecure (8443), started by nlab with an empty routing folder
rm -rf /home/learner/lab/traefik/dynamic
mkdir -p /home/learner/lab/traefik/dynamic
cat > /home/learner/lab/traefik/traefik.yml <<'EOF'
global:
  checkNewVersion: false
  sendAnonymousUsage: false
entryPoints:
  web:
    address: ":8480"
    http:
      redirections:
        entryPoint:
          to: websecure
          scheme: https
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
