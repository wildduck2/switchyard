# a three-node swarm: node1 is the manager, node2 and node3 are workers. A node that left or was
# removed joins again, and the entries such nodes left behind are removed.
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
# A task joining an overlay network is REJECTED when a VXLAN interface for that network's VNI is
# still in the node's own namespace: `subnet sandbox join failed for "10.0.1.0/24": error creating
# vxlan interface: file exists`. In a working node there are none there - the driver creates each in
# the node's namespace and then moves it into its network's - so one still sitting here is left
# over from a daemon stop or start that did not finish its cleanup. A course run stops and starts
# node1's daemon many times, which is why node1 collects these and the workers do not, and why a
# whole run's worth of overlay tasks pile up behind one interface nothing is using: it is `state
# DOWN`, and the next network handed the same VNI cannot create its own under that name.
# routing-mesh-and-overlays.md and node-failure-drill.md both teach this, and the drill deletes one
# by hand after establishing that it is safe. Clear them before a lesson allocates any network.
for n in node1 node2 node3; do
  if [ "$n" = node1 ]; then r=""; else r="ssh -n $n"; fi
  for dev in $($r ip -o link show type vxlan 2>/dev/null | sed -n 's/^[0-9][0-9]*: *\(vx-[^:@ ]*\).*/\1/p'); do
    $r sudo ip link delete "$dev" >/dev/null 2>&1
  done
done
