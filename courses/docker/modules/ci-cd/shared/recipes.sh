# a repository with a Dockerfile that passes the build checks, and a base image's Dockerfile in base/
mkdir -p /home/learner/lab/ci/recipes/base && cd /home/learner/lab/ci/recipes
printf 'FROM alpine\nCMD ["cat", "/base"]\n' > Dockerfile
printf 'FROM alpine:3.22\nRUN echo "from the base" > /base\n' > base/Dockerfile
[ -d .git ] || git init -q -b main
git add Dockerfile base/Dockerfile && git -c user.name=lab -c user.email=lab@example.com commit -qm "app" 2>/dev/null
true
