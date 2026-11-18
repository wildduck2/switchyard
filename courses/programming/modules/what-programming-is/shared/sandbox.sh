# the sandbox lesson's folders in /home/learner/lab/what-programming-is: a desk to tidy and a letter to
# finish; a folder that is already there is kept as it is, so pressing Prepare again keeps your work
mkdir -p /home/learner/lab/what-programming-is
d=/home/learner/lab/what-programming-is/desk
if [ ! -d "$d" ]; then
  mkdir "$d"
  cat > "$d/pancakes.txt" <<'EOF'
Pancakes for four
200 g flour
2 eggs
300 ml milk
EOF
  cat > "$d/soup.txt" <<'EOF'
Tomato soup for two
6 tomatoes
1 onion
500 ml water
EOF
  cat > "$d/notes.txt" <<'EOF'
Water the plants
Return the library books
EOF
  cat > "$d/notes-old.txt" <<'EOF'
Buy a new kettle
EOF
fi
d=/home/learner/lab/what-programming-is/letter
if [ ! -d "$d" ]; then
  mkdir "$d"
  cat > "$d/letter.txt" <<'EOF'
Dear librarian,

Please keep the book NAME OF THE BOOK for me.
I will collect it on Saturday.

Thank you!
EOF
fi
