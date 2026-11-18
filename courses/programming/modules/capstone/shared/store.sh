# the budget tracker in ~/lab/capstone/budget as the lesson "Saving and loading" starts from it:
# money.rs and entry.rs finished. A tracker that is already there is kept as it is
@include mk.sh
d=/home/learner/lab/capstone/budget
if [ ! -e "$d/Cargo.toml" ]; then
mk "$d" <<'RS'
@include sol/main-0.rs
RS
cat > "$d/src/lib.rs" <<'RS'
@include sol/lib-3.rs
RS
cat > "$d/src/money.rs" <<'RS'
@include sol/money-2.rs
RS
cat > "$d/src/entry.rs" <<'RS'
@include sol/entry-5.rs
RS
fi
