# checkpoint 3: release 1 in the registry as 127.0.0.1:5000/status:1, built by Bake unless it is
# there already, and signed with the team's key and release=1
cd /home/learner/lab/release
curl -sf -o /dev/null -H 'Accept: application/vnd.oci.image.index.v1+json' 127.0.0.1:5000/v2/status/manifests/1 ||
  VERSION=1 docker buildx bake --metadata-file meta.json >/dev/null 2>&1
d1=$(docker buildx imagetools inspect 127.0.0.1:5000/status:1 --format '{{json .Manifest}}' | jq -r .digest)
cosign verify --key cosign.pub --insecure-ignore-tlog=true -a release=1 127.0.0.1:5000/status@$d1 >/dev/null 2>&1 ||
  COSIGN_PASSWORD=lab-pass cosign sign --yes --key cosign.key --signing-config offline.json -a release=1 127.0.0.1:5000/status@$d1 >/dev/null 2>&1
# and nothing later than release 1: a task that ships release 2 or 3 must start without them, or
# its checks would pass on the artifacts a previous attempt left in the registry. A signature is
# a tag of its own, sha256-<digest>.sig, so it has to go too, or a reproducible rebuild of the
# same release would verify without being signed again.
for t in 2 3; do
  d=$(crane digest 127.0.0.1:5000/status:$t 2>/dev/null)
  [ -n "$d" ] && crane delete "127.0.0.1:5000/status:$(echo "$d" | tr : -).sig" >/dev/null 2>&1
  crane delete 127.0.0.1:5000/status:$t >/dev/null 2>&1
done
true
