# checkpoint 5: 1.0.0 pushed to localhost:5000 and compose.yaml deploying it by digest
@include registry.sh
cd /home/learner/lab/m12
if ! grep -q '@sha256:' compose.yaml; then
  docker tag capstone/api:1.0.0 localhost:5000/capstone/api:1.0.0
  docker push -q localhost:5000/capstone/api:1.0.0 >/dev/null
  digest=$(docker buildx imagetools inspect localhost:5000/capstone/api:1.0.0 --format '{{.Manifest.Digest}}')
  sed -i -e '/^    build: \.\/api$/d' -e "s#image: capstone/api:1.0.0#image: localhost:5000/capstone/api@$digest#" compose.yaml
fi
