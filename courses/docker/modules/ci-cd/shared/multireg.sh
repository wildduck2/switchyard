# two registries that need a login: localhost:5000 (ci, ci-pass) and localhost:5001 (mirror, mirror-pass),
# and an app's repository in /home/learner/lab/ci/multireg
for r in "registry 5000 ci ci-pass" "registry2 5001 mirror mirror-pass"; do
  set -- $r
  if [ "$(curl -s -o /dev/null -w '%{http_code}' localhost:$2/v2/)" != 401 ]; then
    docker rm -f -v "$1" >/dev/null 2>&1
    mkdir -p "/home/learner/lab/ci/auth/$1" && htpasswd -Bbn "$3" "$4" > "/home/learner/lab/ci/auth/$1/htpasswd"
    docker run -d --name "$1" -p "$2:5000" -v "/home/learner/lab/ci/auth/$1:/auth" -e REGISTRY_AUTH=htpasswd \
      -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd registry:3 >/dev/null
    for i in $(seq 1 10); do [ "$(curl -s -o /dev/null -w '%{http_code}' localhost:$2/v2/)" = 401 ] && break; sleep 1; done
  fi
done
mkdir -p /home/learner/lab/ci/multireg && cd /home/learner/lab/ci/multireg
printf 'FROM alpine:3.22\nRUN echo "built for $(uname -m)" > /msg\nCMD ["cat", "/msg"]\n' > Dockerfile
[ -d .git ] || { git init -q -b main && git remote add origin https://github.com/lab/app.git; }
git add Dockerfile && git -c user.name=lab -c user.email=lab@example.com commit -qm "app" >/dev/null 2>&1
docker pull -q moby/buildkit:buildx-stable-1 >/dev/null
true
