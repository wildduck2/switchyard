# checkpoint 4: gate.sh from "The policy gate", and the scanner database
cd /home/learner/lab/release
[ -s gate.sh ] || cat > gate.sh <<'GATE'
#!/bin/sh
# gate.sh IMAGE@DIGEST: exits 0 only for a release that may be deployed
ref=$1
key=/home/learner/lab/release/cosign.pub
case $ref in
  *@sha256:*) ;;
  *) echo "refused: $ref is not pinned by digest"; exit 1 ;;
esac
cosign verify --key "$key" --insecure-ignore-tlog=true "$ref" >/dev/null 2>&1 ||
  { echo "refused: $ref has no signature from $key"; exit 1; }
[ "$(docker buildx imagetools inspect "$ref" --format '{{json .SBOM}}' | jq 'length')" -gt 0 ] 2>/dev/null ||
  { echo "refused: $ref has no SBOM"; exit 1; }
for platform in $(docker buildx imagetools inspect "$ref" --format '{{json .Manifest}}' |
    jq -r '.manifests[] | select(.platform.os != "unknown") | .platform.os + "/" + .platform.architecture'); do
  trivy image -q --skip-db-update --image-src remote --platform "$platform" --scanners vuln \
      --severity HIGH,CRITICAL --ignore-unfixed --exit-code 1 "$ref" >/dev/null 2>&1 ||
    { echo "refused: $ref has fixable HIGH or CRITICAL vulnerabilities on $platform"; exit 1; }
done
echo "passed: $ref"
GATE
chmod +x gate.sh
trivy image -q --download-db-only
