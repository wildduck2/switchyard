# a registry on localhost:5000, and a web server's repository in /home/learner/lab/ci/web
docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
for i in $(seq 1 10); do curl -sf localhost:5000/v2/ >/dev/null && break; sleep 1; done
mkdir -p /home/learner/lab/ci/web && cd /home/learner/lab/ci/web
printf '<h1>hello from ci</h1>\n' > index.html
printf 'FROM busybox:1.37\nCOPY index.html /www/\nEXPOSE 8080\nCMD ["httpd", "-f", "-p", "8080", "-h", "/www"]\n' > Dockerfile
[ -d .git ] || { git init -q -b main && git remote add origin https://github.com/lab/web.git; }
git add Dockerfile index.html && git -c user.name=lab -c user.email=lab@example.com commit -qm "web server" 2>/dev/null
# what the workflow pulls, and the scanner's database, so a run downloads nothing
docker pull -q busybox:1.37 >/dev/null
trivy image -q --download-db-only
