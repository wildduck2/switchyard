# the budget tracker in ~/lab/capstone/budget as the lesson "The spec" starts from it: the plan's
# first file, money.rs, with format_amount done and parse_amount to write. A tracker that is already
# there is kept as it is
@include mk.sh
d=/home/learner/lab/capstone/budget
if [ ! -e "$d/Cargo.toml" ]; then
mk "$d" <<'RS'
@include sol/main-0.rs
RS
cat > "$d/src/lib.rs" <<'RS'
@include sol/lib-0.rs
RS
cat > "$d/src/money.rs" <<'RS'
@include sol/money-0.rs
RS
fi
