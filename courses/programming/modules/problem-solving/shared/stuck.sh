# the when-you-are-stuck lesson's packages, in /home/learner/lab/problem-solving
@include lib.sh
if [ ! -e /home/learner/lab/problem-solving/word_count/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/word_count
  cat > /home/learner/lab/problem-solving/word_count/src/lib.rs <<'RS'
// How many words `text` has. A word is a run of characters that are not
// whitespace: spaces, tabs and line breaks.
//
// The village newsletter's word counter says that this text has 13 words,
// and it has 10:
//   "  The  village fete is on Saturday,\tfrom 2 until 5. "
pub fn count_words(text: &str) -> usize {
    let mut words = 1;
    for c in text.chars() {
        if c == ' ' {
            words += 1;
        }
    }
    words
}
RS
fi
if [ ! -e /home/learner/lab/problem-solving/weather_summary/src/lib.rs ]; then
  lib /home/learner/lab/problem-solving/weather_summary
  cat > /home/learner/lab/problem-solving/weather_summary/src/lib.rs <<'RS'
// A weather station sends one letter for each hour: S for sunny, C for cloudy
// and R for rain. The summary gives each run of the same letter as the letter
// and how many hours it lasted, with a space between runs:
//   "SSSCRR" is "S3 C1 R2", and no hours at all is "".
pub fn summary(hours: &str) -> String {
    todo!("the summary of {hours:?}")
}
RS
fi
