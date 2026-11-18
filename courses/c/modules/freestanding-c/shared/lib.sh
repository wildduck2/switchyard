# keep FILE writes stdin only when FILE is absent (the learner's work); force FILE always writes it
keep() { [ -f "$1" ] || cat > "$1"; }
force() { cat > "$1"; }
