# kind's local registry, with a login: the container kind-registry on the kind network, where the
# nodes reach it by name, published on localhost:5001 for docker push; each node's containerd
# fetches localhost:5001/... from it. It holds localhost:5001/lab/private:1, pushed as lab.
if [ "$(curl -s -o /dev/null -w '%{http_code}' localhost:5001/v2/)" != 401 ]; then
  docker rm -f -v kind-registry >/dev/null 2>&1
  mkdir -p /home/learner/lab/k8s/auth && htpasswd -Bbn lab lab-pass > /home/learner/lab/k8s/auth/htpasswd
  docker run -d --name kind-registry --network kind -p 127.0.0.1:5001:5000 -v /home/learner/lab/k8s/auth:/auth \
    -e REGISTRY_AUTH=htpasswd -e REGISTRY_AUTH_HTPASSWD_REALM=lab -e REGISTRY_AUTH_HTPASSWD_PATH=/auth/htpasswd registry:3 >/dev/null
  for i in 1 2 3 4 5; do curl -s -o /dev/null --max-time 2 localhost:5001/v2/ && break; sleep 1; done
fi
docker exec lab-control-plane sh -c 'mkdir -p /etc/containerd/certs.d/localhost:5001 && printf "%s\n" "[host.\"http://kind-registry:5000\"]" > /etc/containerd/certs.d/localhost:5001/hosts.toml'
if ! curl -sf -o /dev/null -u lab:lab-pass localhost:5001/v2/lab/private/manifests/1; then
  mkdir -p /home/learner/lab/k8s/private && cd /home/learner/lab/k8s/private
  printf 'FROM busybox:1.37\nRUN mkdir /www && echo "a private image" > /www/index.html\nCMD ["httpd", "-f", "-p", "8080", "-h", "/www"]\n' > Dockerfile
  echo lab-pass | docker login -u lab --password-stdin localhost:5001 >/dev/null 2>&1
  docker build -q -t localhost:5001/lab/private:1 . >/dev/null && docker push -q localhost:5001/lab/private:1 >/dev/null
  docker logout localhost:5001 >/dev/null 2>&1
  cd /home/learner/lab/k8s
fi
