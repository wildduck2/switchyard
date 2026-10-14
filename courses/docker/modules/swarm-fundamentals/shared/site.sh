# a registry service every node reaches at 127.0.0.1:5000, holding site:1 and site:2
docker service inspect registry >/dev/null 2>&1 ||
  docker service create -q --name registry --publish 5000:5000 registry:3 >/dev/null
i=0
until wget -q -O /dev/null http://127.0.0.1:5000/v2/ || [ $i -ge 30 ]; do i=$((i + 1)); sleep 1; done
for v in 1 2; do
  wget -qO- http://127.0.0.1:5000/v2/site/tags/list 2>/dev/null | grep -q "\"$v\"" && continue
  mkdir -p /home/learner/lab/swarm/site/v$v
  printf 'FROM nginx:alpine\nRUN echo v%s > /usr/share/nginx/html/index.html\n' $v > /home/learner/lab/swarm/site/v$v/Dockerfile
  docker build -q -t 127.0.0.1:5000/site:$v /home/learner/lab/swarm/site/v$v >/dev/null
  docker push -q 127.0.0.1:5000/site:$v >/dev/null
done
