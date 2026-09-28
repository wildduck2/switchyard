# node2 and node3 promoted, and counted: a new manager joins the quorum once it shows Reachable
docker node promote node2 node3 >/dev/null
for i in $(seq 60); do
  [ "$(docker node ls -f role=manager --format '{{.ManagerStatus}}' | grep -c Reachable)" = 2 ] && break
  sleep 1
done
