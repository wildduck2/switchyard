# setprop KEY VALUE writes KEY=VALUE into the node's server.properties, replacing any line for KEY,
# so running it twice leaves the same file. The node reads it at its next start (restart.sh).
setprop() {
  sed -i "/^$(printf '%s' "$1" | sed 's/[.]/[.]/g')=/d" /etc/kafka/server.properties
  printf '%s=%s\n' "$1" "$2" >> /etc/kafka/server.properties
}
