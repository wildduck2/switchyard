# Pebble and the lab DNS, started once: nlab acme only when nothing listens on Pebble's port
ss -Hltn '( sport = :14000 )' | grep -q . || nlab acme > /dev/null
