# images the gate must refuse, each pushed once: unsigned:1 has an SBOM but no signature,
# nosbom:1 is signed with no SBOM, old:1 (Alpine 3.19.0) is signed with an SBOM and has fixable
# HIGH vulnerabilities, and forged:1 is release 1 copied to another repository and signed there
# with a key that is not the team's
cd /home/learner/lab/release
has() { curl -sf -o /dev/null -H 'Accept: application/vnd.oci.image.index.v1+json' -H 'Accept: application/vnd.oci.image.manifest.v1+json' 127.0.0.1:5000/v2/$1/manifests/1; }
sign() { COSIGN_PASSWORD=${2:-lab-pass} cosign sign --yes --key ${3:-cosign.key} --signing-config offline.json 127.0.0.1:5000/$1@$(crane digest 127.0.0.1:5000/$1:1) >/dev/null 2>&1; }
has unsigned || printf 'FROM busybox:1.37\nCMD ["true"]\n' | docker buildx build -q --sbom=true -t 127.0.0.1:5000/unsigned:1 --push - >/dev/null 2>&1
has nosbom || { printf 'FROM busybox:1.37\nCMD ["true"]\n' | docker buildx build -q --sbom=false --provenance=false -t 127.0.0.1:5000/nosbom:1 --push - >/dev/null 2>&1; sign nosbom; }
has old || { printf 'FROM alpine:3.19.0\nCMD ["true"]\n' | docker buildx build -q --sbom=true -t 127.0.0.1:5000/old:1 --push - >/dev/null 2>&1; sign old; }
if ! has forged; then
  mkdir -p /home/learner/lab/forger
  [ -s /home/learner/lab/forger/cosign.key ] || (cd /home/learner/lab/forger && COSIGN_PASSWORD=forger cosign generate-key-pair >/dev/null 2>&1)
  crane copy 127.0.0.1:5000/status:1 127.0.0.1:5000/forged:1 >/dev/null 2>&1
  sign forged forger /home/learner/lab/forger/cosign.key
fi
