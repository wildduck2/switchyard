# Test and apply the configuration, then wait until the front door answers on its health page
sudo nginx -t -q && sudo nginx -s reload
if [ -f /etc/nginx/conf.d/10-acme.conf ]; then
    i=0; until curl -fsS -m 5 -o /dev/null --cacert /home/learner/lab/pebble-root.pem https://www.example.test/healthz 2>/dev/null || [ $i -ge 90 ]; do i=$((i+1)); sleep 1; done
else
    i=0; until [ "$(curl -sS -m 5 http://www.example.test/healthz 2>/dev/null)" = ok ] || [ $i -ge 30 ]; do i=$((i+1)); sleep 1; done
fi
true
