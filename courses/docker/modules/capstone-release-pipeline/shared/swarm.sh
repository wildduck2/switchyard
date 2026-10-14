# a three-node swarm with node1 as its manager; engines an earlier task stopped start again,
# and a node that left joins again
mkdir -p /home/learner/lab/release
sudo sandbox-dockerd start >/dev/null
for n in node2 node3; do ssh -n $n sudo sandbox-dockerd start >/dev/null; done
# --advertise-addr names the interface, since a user-defined network from an earlier lesson
# leaves a second address behind and a bare init then refuses to choose
[ "$(docker info -f '{{.Swarm.LocalNodeState}}')" = active ] || docker swarm init --advertise-addr eth0 >/dev/null
for n in node2 node3; do
  if [ "$(ssh -n $n docker info -f '{{.Swarm.LocalNodeState}}')" != active ]; then
    # forget the entry it left behind, if it was not removed
    docker node demote $n >/dev/null 2>&1
    docker node rm --force $n >/dev/null 2>&1
    ssh -n $n docker swarm join --token "$(docker swarm join-token -q worker)" node1:2377 >/dev/null
  fi
done
for n in node1 node2 node3; do docker node update --availability active $n >/dev/null; done
# a node can be active locally, and known to this manager, while the manager still has it
# down: one that just joined is waiting for its first heartbeat, and after a CA rotation it is
# waiting for a new certificate. The scheduler places nothing on a node that is not ready, so
# a service asking for one task per node would never converge. Wait for all three.
for n in node1 node2 node3; do
  i=0
  while [ "$(docker node inspect -f '{{.Status.State}}' $n 2>/dev/null)" != ready ] && [ "$i" -lt 60 ]; do
    i=$((i + 1)); sleep 0.5
  done
done
