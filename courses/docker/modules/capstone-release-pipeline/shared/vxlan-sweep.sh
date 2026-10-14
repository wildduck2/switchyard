# An Engine that stops with an overlay task on it leaves that task's VXLAN device behind in the
# node's own namespace, DOWN. It carries nothing, but it holds the name the next task for the same
# VNI needs, so that task is rejected with
#   network sandbox join failed: ... error creating vxlan interface: file exists
# and with max_failure_ratio at 0 one rejection rolls back the release the lesson just shipped. It
# outlives a sandbox reset, because it is neither a container, a network nor a volume. A live
# overlay's VXLAN sits inside the network's own namespace and never here, so a DOWN one here is
# always a leftover; only run this with the stack down.
for n in node1 node2 node3; do
  for l in $(ssh -n "$n" ip -o link show type vxlan 2>/dev/null | awk -F': ' '/state DOWN/ {print $2}'); do
    ssh -n "$n" sudo ip link delete "$l" 2>/dev/null
  done
done
