# the unprivileged Alpine image, pulled only when it is missing: Docker Hub counts every pull
docker image inspect nginx/nginx-unprivileged:1.31.8-alpine > /dev/null 2>&1 || docker pull -q nginx/nginx-unprivileged:1.31.8-alpine > /dev/null
