# nginx:1.31.8, pulled only when it is missing: Docker Hub counts every pull
docker image inspect nginx:1.31.8 > /dev/null 2>&1 || docker pull -q nginx:1.31.8 > /dev/null
