# a registry on localhost:5000 that needs a login (ci, ci-pass), and an app's repository in /home/learner/lab/ci/app
if [ "$(curl -s -o /dev/null -w '%{http_code}' localhost:5000/v2/)" != 401 ]; then
  docker rm -f -v registry >/dev/null 2>&1
  mkdir -p /home/learner/lab/ci/auth && htpasswd -Bbn ci ci-pass > /home/learner/lab/ci/auth/htpasswd
  docker run -d --name registry -p 5000:5000 -v /home/learner/lab/ci/auth:/auth -e REGISTRY_AUTH=htpasswd \
    -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd registry:3 >/dev/null
  for i in $(seq 1 10); do [ "$(curl -s -o /dev/null -w '%{http_code}' localhost:5000/v2/)" = 401 ] && break; sleep 1; done
fi
mkdir -p /home/learner/lab/ci/app && cd /home/learner/lab/ci/app
printf 'FROM alpine:3.22\nRUN echo "released" > /msg\nCMD ["cat", "/msg"]\n' > Dockerfile
[ -d .git ] || { git init -q -b main && git remote add origin https://github.com/lab/app.git; }
git add Dockerfile && git -c user.name=lab -c user.email=lab@example.com commit -qm "app" 2>/dev/null
# the image Buildx runs BuildKit from, so a run downloads nothing
docker pull -q moby/buildkit:buildx-stable-1 >/dev/null
