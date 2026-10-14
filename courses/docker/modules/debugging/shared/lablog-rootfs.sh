# a root filesystem for the managed lablog plugin: python:3.14-alpine with lablog.py at /
mkdir -p /home/learner/lab/m09/managed && cd /home/learner/lab/m09/managed
docker plugin rm -f lab/shipper >/dev/null 2>&1
docker rm -f -v shipcheck >/dev/null 2>&1
if [ ! -f rootfs/lablog.py ]; then
  id=$(docker create python:3.14-alpine true) && mkdir -p rootfs && docker export "$id" | tar -x -C rootfs && docker rm -f -v "$id" >/dev/null
  cat > rootfs/lablog.py <<'PLUGIN'
@include lablog.py
PLUGIN
fi
true
