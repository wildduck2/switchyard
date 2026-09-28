# a three-node swarm: node1 is the manager, node2 and node3 are workers
[ "$(docker info -f '{{.Swarm.LocalNodeState}}')" = active ] || docker swarm init >/dev/null
for n in node2 node3; do
  [ "$(ssh -n $n docker info -f '{{.Swarm.LocalNodeState}}')" = active ] ||
    ssh -n $n docker swarm join --token "$(docker swarm join-token -q worker)" node1:2377 >/dev/null
done
