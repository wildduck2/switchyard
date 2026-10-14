# web: three nginx replicas published on port 8080, on nodes that all take work
for n in node1 node2 node3; do docker node update --availability active $n >/dev/null; done
if docker service inspect web >/dev/null 2>&1; then
  # --force matters here. The items in a lesson share one service, and an earlier one may have
  # stopped node1's engine, which moved node1's task away for good: a plain `update --replicas 3`
  # then sees three healthy tasks and rebalances nothing, leaving node1 with none. --force
  # restarts them all, so the spread preference below gets to place one on each node again.
  docker service update -q --detach=false --force --replicas 3 web >/dev/null
else
  # `spread` is a preference, not a limit: with three nodes active it puts one task on each, so
  # node1 always has its own - but when a lesson has reduced the cluster to one node it will
  # still place all three there. A hard --replicas-max-per-node 1 gets the first half of that
  # and breaks the second, which is what the force-new-cluster and worker-fails items need.
  docker service create -q --detach=false --name web --replicas 3 \
    --placement-pref 'spread=node.id' --publish 8080:80 nginx:alpine >/dev/null
fi
# Lessons here go on to stop two of the three managers, so it is not enough for the service to
# exist: node1 needs a task of its own running first. Once the other two are down the routing
# mesh can only answer on node1 from a task already there, and with the quorum gone the
# orchestrator cannot place a missing one - so a check that retried would never recover.
# --detach=false waits for the service to converge; this waits for node1 specifically.
for i in $(seq 60); do
  [ "$(docker service ps web -f desired-state=running -f node=node1 --format '{{.CurrentState}}' | grep -c '^Running')" -ge 1 ] && break
  sleep 1
done
