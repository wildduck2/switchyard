# a registry on localhost:5000
docker inspect registry >/dev/null 2>&1 || docker run -d --name registry -p 5000:5000 registry:3 >/dev/null
docker start registry >/dev/null; sleep 2
