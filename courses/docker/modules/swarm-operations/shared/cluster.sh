# a three-node swarm with node1 as its manager. Engines an earlier task stopped start again, a locked
# node1 is unlocked with the key saved in /root/lab/swarm/unlock.key, a node that left or was removed
# joins again, and the entries such nodes left behind are removed.
mkdir -p /root/lab/swarm
sandbox-dockerd start >/dev/null
for n in node2 node3; do ssh -n $n sandbox-dockerd start >/dev/null; done
if [ "$(docker info -f '{{.Swarm.LocalNodeState}}')" = locked ] && [ -s /root/lab/swarm/unlock.key ]; then
  docker swarm unlock </root/lab/swarm/unlock.key >/dev/null
fi
[ "$(docker info -f '{{.Swarm.LocalNodeState}}')" = active ] || docker swarm init >/dev/null
ids=$(docker info -f '{{.Swarm.NodeID}}')
for n in node2 node3; do
  state=$(ssh -n $n "docker info -f '{{.Swarm.LocalNodeState}} {{.Swarm.NodeID}}'")
  if [ "${state%% *}" != active ] || ! docker node inspect "${state#* }" >/dev/null 2>&1; then
    # it left, or this swarm no longer knows it (removed while it was up, or a new swarm): join again
    ssh -n $n docker swarm leave --force >/dev/null 2>&1
    ssh -n $n docker swarm join --token "$(docker swarm join-token -q worker)" node1:2377 >/dev/null
    state=$(ssh -n $n "docker info -f '{{.Swarm.LocalNodeState}} {{.Swarm.NodeID}}'")
  fi
  ids="$ids ${state#* }"
done
# forget the entries nodes left behind when they joined again under a new ID
for id in $(docker node ls -q); do
  case " $ids " in
    *" $id "*) ;;
    *) docker node demote $id >/dev/null 2>&1; docker node rm --force $id >/dev/null 2>&1 ;;
  esac
done
