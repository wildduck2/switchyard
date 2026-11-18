@include site-files.sh
# not running, so the task starts it itself: a running one, daemon or not, is stopped by its pid file
p=$(cat /home/learner/lab/site/logs/nginx.pid 2>/dev/null)
if [ -n "$p" ] && kill -0 "$p" 2>/dev/null; then
  /usr/sbin/nginx -p /home/learner/lab/site -c nginx.conf -e logs/error.log -s stop
  i=0
  while kill -0 "$p" 2>/dev/null && [ $i -lt 50 ]; do i=$((i + 1)); sleep 0.2; done
fi
