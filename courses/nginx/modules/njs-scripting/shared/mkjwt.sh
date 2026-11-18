# mk PAYLOAD [KEY]: an HS256 JWT for the JSON PAYLOAD, signed with KEY (default lab-jwt-secret)
mk() {
  h=$(printf '%s' '{"alg":"HS256","typ":"JWT"}' | openssl base64 -A | tr +/ -_ | tr -d =)
  p=$(printf '%s' "$1" | openssl base64 -A | tr +/ -_ | tr -d =)
  s=$(printf '%s' "$h.$p" | openssl dgst -sha256 -hmac "${2:-lab-jwt-secret}" -binary | openssl base64 -A | tr +/ -_ | tr -d =)
  echo "$h.$p.$s"
}
