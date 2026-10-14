# watch.sh from "Update and roll back"
cat > /home/learner/lab/release/watch.sh <<'EOF'
#!/bin/sh
# watch.sh start | stop | report
# asks http://127.0.0.1:8090/ five times a second while it runs, and logs one line per answer
# to watch.log: the time and the reply, or FAILED when there was none within a second
cd "$(dirname "$0")"
case $1 in
  start)
    ./watch.sh stop >/dev/null
    : > watch.log
    (while :; do
      echo "$(date +%T) $(curl -s --max-time 1 127.0.0.1:8090/ || echo FAILED)" >> watch.log
      sleep 0.2
    done) >/dev/null 2>&1 &
    echo $! > watch.pid
    echo "watching, pid $(cat watch.pid)" ;;
  stop)
    [ -s watch.pid ] && kill "$(cat watch.pid)" 2>/dev/null
    rm -f watch.pid
    ./watch.sh report ;;
  report)
    total=$(grep -c . watch.log 2>/dev/null)
    failed=$(grep -c FAILED watch.log 2>/dev/null)
    echo "${total:-0} requests, ${failed:-0} failed"
    grep -o 'release [^ ]*' watch.log 2>/dev/null | sort | uniq -c ;;
  *) echo "usage: watch.sh start | stop | report" >&2; exit 2 ;;
esac
EOF
chmod +x /home/learner/lab/release/watch.sh
