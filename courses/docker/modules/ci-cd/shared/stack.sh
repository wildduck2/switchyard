# a repository in /home/learner/lab/ci/stack: a web server, and a Compose project that tests it
mkdir -p /home/learner/lab/ci/stack/www && cd /home/learner/lab/ci/stack
echo ok > www/health
printf 'FROM busybox:1.37\nCOPY www /www\nEXPOSE 8080\nCMD ["httpd", "-f", "-v", "-p", "8080", "-h", "/www"]\n' > Dockerfile
cat > compose.yaml <<'COMPOSE'
name: stack

services:
  web:
    image: lab/stack:ci
    healthcheck:
      test: ["CMD", "wget", "-qO-", "http://localhost:8080/health"]
      interval: 1s
      retries: 10

  tests:
    image: busybox:1.37
    profiles: [test]
    depends_on:
      web:
        condition: service_healthy
    command:
      - sh
      - -c
      - 'body=$$(wget -qO- http://web:8080/health); [ "$$body" = ok ] || { echo "health check said: $$body"; exit 1; }; echo "health check passed"'
COMPOSE
[ -d .git ] || { git init -q -b main && git remote add origin https://github.com/lab/stack.git; }
git add Dockerfile compose.yaml www && git -c user.name=lab -c user.email=lab@example.com commit -qm "stack" 2>/dev/null
docker pull -q busybox:1.37 >/dev/null
