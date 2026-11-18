# the budget tracker in ~/lab/capstone/budget as the lesson "Finishing touches" starts from it:
# every command working, before the finishing touches. A tracker that is already there is kept as it
# is
@include mk.sh
d=/home/learner/lab/capstone/budget
if [ ! -e "$d/Cargo.toml" ]; then
mk "$d" <<'RS'
@include sol/main-11.rs
RS
cat > "$d/src/lib.rs" <<'RS'
@include sol/lib-12.rs
RS
cat > "$d/src/money.rs" <<'RS'
@include sol/money-2.rs
RS
cat > "$d/src/entry.rs" <<'RS'
@include sol/entry-12.rs
RS
cat > "$d/src/store.rs" <<'RS'
@include sol/store-8.rs
RS
cat > "$d/src/commands.rs" <<'RS'
@include sol/commands-13.rs
RS
cat > "$d/src/report.rs" <<'RS'
@include sol/report-13.rs
RS
fi
