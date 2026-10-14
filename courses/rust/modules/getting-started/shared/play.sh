# play: builds /home/learner/lab/guessing_game, runs it on standard input for at most ten seconds and
# prints what it writes to standard output, or why it could not run
play() {
  cd /home/learner/lab/guessing_game 2>/dev/null || { echo "There is no folder /home/learner/lab/guessing_game"; return 1; }
  b=$(sy-build . </dev/null) || { echo "build failed: $b"; return 1; }
  timeout -s KILL 10 ./target/debug/guessing_game 2>/dev/null
}
# secret: plays one game, typing 1 to 100 in order, and prints its secret number: the one the
# game prints, or else the guess it said "You win!" to
secret() {
  seq 1 100 | play | awk '/^(build failed|There is no)/ {print; f = 1; exit}
    /^The secret number is: / {print $5; f = 1; exit}
    /^You guessed: / {g = $3}
    /^You win!$/ {print g; f = 1; exit}
    END {if (!f) print "none"}'
}
