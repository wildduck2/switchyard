# a three-node swarm with node1 as its manager; engines an earlier task stopped start again,
# and a node that left joins again
mkdir -p /root/lab/release
sandbox-dockerd start >/dev/null
for n in node2 node3; do ssh -n $n sandbox-dockerd start >/dev/null; done
[ "$(docker info -f '{{.Swarm.LocalNodeState}}')" = active ] || docker swarm init >/dev/null
for n in node2 node3; do
  if [ "$(ssh -n $n docker info -f '{{.Swarm.LocalNodeState}}')" != active ]; then
    # forget the entry it left behind, if it was not removed
    docker node demote $n >/dev/null 2>&1
    docker node rm --force $n >/dev/null 2>&1
    ssh -n $n docker swarm join --token "$(docker swarm join-token -q worker)" node1:2377 >/dev/null
  fi
done
for n in node1 node2 node3; do docker node update --availability active $n >/dev/null; done
