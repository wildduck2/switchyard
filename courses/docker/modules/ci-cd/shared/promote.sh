# a registry on localhost:5000 with lab/app:1 and its provenance, and a repository in /home/learner/lab/ci/promote
docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
for i in $(seq 1 10); do curl -sf localhost:5000/v2/ >/dev/null && break; sleep 1; done
mkdir -p /home/learner/lab/ci/promote/app && cd /home/learner/lab/ci/promote
printf 'FROM scratch\nCOPY message.txt /\n' > app/Dockerfile
echo "the release that passed staging" > app/message.txt
curl -sf localhost:5000/v2/lab/app/manifests/1 -o /dev/null -H 'Accept: application/vnd.oci.image.index.v1+json' ||
  docker buildx build -q --provenance=mode=min -t localhost:5000/lab/app:1 --push app >/dev/null
[ -d .git ] || { git init -q -b main && git remote add origin https://github.com/lab/promote.git; }
git add app && git -c user.name=lab -c user.email=lab@example.com commit -qm "app" 2>/dev/null
