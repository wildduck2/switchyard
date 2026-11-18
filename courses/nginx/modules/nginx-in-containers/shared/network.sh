# the module's network, in the documentation range 192.0.2.0/24, so addresses read the same on every machine
docker network inspect lab > /dev/null 2>&1 || docker network create --subnet 192.0.2.0/24 lab > /dev/null
