# web: three nginx replicas published on port 8080, one per node, on nodes that all take work
for n in node1 node2 node3; do docker node update --availability active $n >/dev/null; done
if docker service inspect web >/dev/null 2>&1; then
  docker service update -q --detach=false --replicas 3 --replicas-max-per-node 1 web >/dev/null
else
  docker service create -q --detach=false --name web --replicas 3 --replicas-max-per-node 1 --publish 8080:80 nginx:alpine >/dev/null
fi
# This service is set up for lessons that then stop two of the three managers, so it is not
# enough for the service to exist: node1 needs its own task running first. The routing mesh
# can only answer on node1 from a task that is on node1 once the others are down, and with
# the quorum gone the orchestrator cannot place a missing one - so a check that retries would
# never recover. --detach=false waits for convergence; this waits for node1 specifically.
for i in $(seq 60); do
  [ "$(docker service ps web -f desired-state=running -f node=node1 --format '{{.CurrentState}}' | grep -c '^Running')" = 1 ] && break
  sleep 1
done
