# dice: builds /home/learner/lab/exam_dice without a network and sets $dice to its program, or prints why
# it cannot and returns 1
dice() {
  cd /home/learner/lab/exam_dice 2>/dev/null || { echo "There is no folder /home/learner/lab/exam_dice"; return 1; }
  [ -e Cargo.toml ] || { echo "There is no Cargo.toml in /home/learner/lab/exam_dice"; return 1; }
  b=$(sy-build) || { echo "build failed: $b"; return 1; }
  dice=/home/learner/lab/exam_dice/target/debug/exam_dice
  [ -x "$dice" ] || { echo "There is no program $dice: is the package named exam_dice?"; return 1; }
}
