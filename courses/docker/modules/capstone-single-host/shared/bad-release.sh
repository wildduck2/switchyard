# a broken 1.0.1, pushed and deployed: it needs a CACHE_PORT variable that the deployment does not set
rm -rf /tmp/capstone-1.0.1 && mkdir -p /tmp/capstone-1.0.1 && cp /home/learner/lab/m12/api/app.py /home/learner/lab/m12/api/Dockerfile /tmp/capstone-1.0.1/
cd /tmp/capstone-1.0.1
sed -i 's/^CACHE = .*/CACHE = (os.environ.get("REDIS_HOST", "cache"), int(os.environ["CACHE_PORT"]))/' app.py
sed -i 's/version="1.0.0"/version="1.0.1"/' Dockerfile
docker build -q -t localhost:5000/capstone/api:1.0.1 . >/dev/null && docker push -q localhost:5000/capstone/api:1.0.1 >/dev/null
bad=$(docker buildx imagetools inspect localhost:5000/capstone/api:1.0.1 --format '{{.Manifest.Digest}}')
cd /home/learner/lab/m12 && sed -i "s#image: localhost:5000/capstone/api@sha256:[0-9a-f]*#image: localhost:5000/capstone/api@$bad#" compose.yaml
# up -d fails here on purpose: web waits for api to be healthy and it never will be
docker compose up -d >/dev/null 2>&1; true
