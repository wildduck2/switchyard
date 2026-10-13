# an app's repository in /home/learner/lab/ci/gbapp, for a workflow that calls docker/github-builder
mkdir -p /home/learner/lab/ci/gbapp/.github/workflows && cd /home/learner/lab/ci/gbapp
printf 'FROM alpine:3.22\nARG VERSION=dev\nRUN echo "$VERSION" > /version\nCMD ["cat", "/version"]\n' > Dockerfile
[ -d .git ] || git init -q -b main
git add Dockerfile && git -c user.name=lab -c user.email=lab@example.com commit -qm "app" >/dev/null 2>&1
true
