kafka-server-stop.sh --node-id=7 >/dev/null 2>&1 || true
timeout 60 sh -c 'while pgrep -f "lab/[n]7/server.properties" >/dev/null; do sleep 1; done' || pkill -KILL -f 'lab/[n]7/server.properties' || true
rm -rf /home/learner/lab/n7 /var/lib/klab/n7
mkdir -p /home/learner/lab/n7 /var/lib/klab/n7
