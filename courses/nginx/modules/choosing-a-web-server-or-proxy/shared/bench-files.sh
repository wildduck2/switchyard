# The measuring lesson's files: ~/lab/bench/site/1k.txt (1,024 bytes) and the ~/lab/bench/run script, which runs
# h2load once and appends one line to ~/lab/bench/results.txt with the rate, the counts and the CPU time
# the server's processes used during the run
mkdir -p /home/learner/lab/bench/site
printf '%01023d\n' 0 > /home/learner/lab/bench/site/1k.txt
cat > /home/learner/lab/bench/run <<'EOF'
# sh ~/lab/bench/run NAME URL REQUESTS PID: one h2load run, one line in ~/lab/bench/results.txt
name=$1 url=$2 n=$3 pid=$4
ticks() {
    t=0
    for p in $pid $(pgrep -P "$pid"); do
        t=$((t + $(awk '{print $14 + $15}' "/proc/$p/stat" 2>/dev/null || echo 0)))
    done
    echo "$t"
}
before=$(ticks)
out=$(h2load --h1 -n "$n" -c 20 "$url")
after=$(ticks)
printf '%s\n' "$out" | awk -v name="$name" -v used=$((after - before)) -v hz="$(getconf CLK_TCK)" '
    /^finished in/ { rate = $4 }
    /^requests:/   { ok = $8; failed = $10 }
    /^traffic:/    { data = $(NF - 1) }
    END { printf "%-13s %10s req/s  %s succeeded  %s failed  %s data  cpu %.2f s\n", name, rate, ok, failed, data, used / hz }
' | tee -a /home/learner/lab/bench/results.txt
EOF
