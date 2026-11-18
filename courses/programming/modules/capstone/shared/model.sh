# the budget tracker in ~/lab/capstone/budget as the lesson "The data model" starts from it: the
# last lesson's tests for parse_amount in money.rs. A tracker that is already there is kept as it is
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
@include sol/money-1.rs
RS
fi
