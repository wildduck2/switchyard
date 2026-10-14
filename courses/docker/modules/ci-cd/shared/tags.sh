# a registry on localhost:5000, and a repository in /home/learner/lab/ci/tags with two event files
docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
for i in $(seq 1 10); do curl -sf localhost:5000/v2/ >/dev/null && break; sleep 1; done
mkdir -p /home/learner/lab/ci/tags && cd /home/learner/lab/ci/tags
printf 'FROM alpine:3.22\nRUN echo "tagged" > /msg\nCMD ["cat", "/msg"]\n' > Dockerfile
[ -d .git ] || { git init -q -b main && git remote add origin https://github.com/lab/tags.git; }
git add Dockerfile && git -c user.name=lab -c user.email=lab@example.com commit -qm "app" 2>/dev/null
echo '{ "ref": "refs/tags/v1.4.2" }' > tag.json
echo '{ "number": 7, "pull_request": { "number": 7, "head": { "ref": "fix-footer" }, "base": { "ref": "main" } } }' > pr.json
# the image Buildx runs BuildKit from, so a run downloads nothing
docker pull -q moby/buildkit:buildx-stable-1 >/dev/null
