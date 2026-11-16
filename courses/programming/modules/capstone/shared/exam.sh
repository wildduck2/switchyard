# the finished budget tracker in ~/lab/capstone/exam/budget, for the exam's practical part, with one
# bug in it for the first task to find. A tracker that is already there is kept as it is
@include mk.sh
d=/home/learner/lab/capstone/exam/budget
if [ ! -e "$d/Cargo.toml" ]; then
mk "$d" <<'RS'
@include sol/main-11.rs
RS
cat > "$d/src/lib.rs" <<'RS'
@include sol/lib-16.rs
RS
cat > "$d/src/money.rs" <<'RS'
@include sol/money-exam.rs
RS
cat > "$d/src/entry.rs" <<'RS'
@include sol/entry-16.rs
RS
cat > "$d/src/store.rs" <<'RS'
@include sol/store-8.rs
RS
cat > "$d/src/commands.rs" <<'RS'
@include sol/commands-16.rs
RS
cat > "$d/src/report.rs" <<'RS'
@include sol/report-13.rs
RS
fi
