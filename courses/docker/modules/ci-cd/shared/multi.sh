# a registry on localhost:5000, and a repository in /home/learner/lab/ci/multi whose build stage runs on the build platform
docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
for i in $(seq 1 10); do curl -sf localhost:5000/v2/ >/dev/null && break; sleep 1; done
mkdir -p /home/learner/lab/ci/multi && cd /home/learner/lab/ci/multi
cat > Dockerfile <<'DOCKERFILE'
# the build stage runs on the builder's own platform, once for each target
FROM --platform=$BUILDPLATFORM alpine:3.22 AS build
ARG TARGETPLATFORM
RUN sleep 5 && echo "built on $(uname -m) for $TARGETPLATFORM" > /platform

# the image for each target only copies, so nothing runs under emulation
FROM alpine:3.22
COPY --from=build /platform /
CMD ["cat", "/platform"]
DOCKERFILE
[ -d .git ] || { git init -q -b main && git remote add origin https://github.com/lab/multi.git; }
git add Dockerfile && git -c user.name=lab -c user.email=lab@example.com commit -qm "multi" 2>/dev/null
# the image Buildx runs BuildKit from, so a run downloads nothing
docker pull -q moby/buildkit:buildx-stable-1 >/dev/null
