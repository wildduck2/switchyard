# checkpoint 1: the project files from "Brief and scaffold" (only written when missing)
mkdir -p /home/learner/lab/m12/api /home/learner/lab/m12/proxy /home/learner/lab/m12/secrets && cd /home/learner/lab/m12
@include app.sh
[ -f api/.dockerignore ] || printf '__pycache__\n*.pyc\n.env\n' > api/.dockerignore
[ -f proxy/default.conf ] || cat > proxy/default.conf <<'EOF'
server {
    listen 80;

    location / {
        proxy_pass http://api:8000;
        proxy_set_header Host $host;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    }
}
EOF
[ -s secrets/api_token.txt ] || { head -c 30 /dev/urandom | base64 > secrets/api_token.txt; sudo chown 10001 secrets/api_token.txt; sudo chmod 400 secrets/api_token.txt; }
