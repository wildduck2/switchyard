# web: three nginx replicas published on port 8080, on nodes that all take work
for n in node1 node2 node3; do docker node update --availability active $n >/dev/null; done
if docker service inspect web >/dev/null 2>&1; then
  docker service update -d -q --replicas 3 web >/dev/null
else
  docker service create -q --name web --replicas 3 --publish 8080:80 nginx:alpine >/dev/null
fi
