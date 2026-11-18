@include site-files.sh
# started unless it already runs: the pid file names a live process. A pid file that `nginx -t`
# left empty, or one a killed nginx left behind, starts it too
p=$(cat /home/learner/lab/site/logs/nginx.pid 2>/dev/null)
if [ -z "$p" ] || ! kill -0 "$p" 2>/dev/null; then
  /usr/sbin/nginx -p /home/learner/lab/site -c nginx.conf -e logs/error.log
fi
i=0
until curl -s -m 2 -o /dev/null http://127.0.0.1:8092/ || [ $i -ge 50 ]; do i=$((i + 1)); sleep 0.2; done
