# checkpoint 1: the registry service on node1, its data in the volume registry, on the routing
# mesh at 127.0.0.1:5000; and the team's key pair and offline signing configuration
if ! docker service inspect registry >/dev/null 2>&1; then
  docker volume create registry >/dev/null
  docker service create -d -q --name registry --constraint node.hostname==node1 \
    --mount type=volume,source=registry,target=/var/lib/registry --publish 5000:5000 registry:3 >/dev/null
fi
for i in $(seq 1 60); do curl -sf -o /dev/null --max-time 2 127.0.0.1:5000/v2/ && break; sleep 1; done
cd /home/learner/lab/release
[ -s cosign.key ] && [ -s cosign.pub ] || { rm -f cosign.key cosign.pub; COSIGN_PASSWORD=lab-pass cosign generate-key-pair >/dev/null 2>&1; }
[ -s offline.json ] || cosign signing-config create --no-default-fulcio --no-default-rekor --no-default-tsa --no-default-oidc --out offline.json >/dev/null 2>&1
