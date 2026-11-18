# the exam's packages in /home/learner/lab/memory-and-ownership/exam: two programs, and a library whose
# functions the checks' tests call
@include mk.sh
@include lib.sh
mk /home/learner/lab/memory-and-ownership/exam/word_list <<'RS'
fn print_all(words: Vec<String>) {
    for word in words {
        println!("{word}");
    }
}

fn add_word(words: &Vec<String>, word: &str) {
    words.push(String::from(word));
}

fn main() {
    let words = vec![String::from("tea"), String::from("cake")];
    add_word(&words, "jam");
    print_all(words);
    let first = &words[0];
    add_word(&words, "scones");
    println!("{} words, the first is {first}", words.len());
}
RS
lib /home/learner/lab/memory-and-ownership/exam/playlist
[ -e /home/learner/lab/memory-and-ownership/exam/playlist/src/lib.rs ] || cat > /home/learner/lab/memory-and-ownership/exam/playlist/src/lib.rs <<'RS'
pub struct Song {
    pub title: String,
    pub seconds: u32,
}

/// A new song with this title and length.
pub fn new_song(title: &str, seconds: u32) -> Song {
    todo!()
}

/// The lengths of all the songs on the playlist added up, in seconds.
pub fn total_seconds(playlist: &[Song]) -> u32 {
    todo!()
}

/// Puts the song at the end of the playlist.
pub fn add_song(playlist: &mut Vec<Song>, song: Song) {
    todo!()
}

/// Makes every song on the playlist `extra` seconds longer.
pub fn lengthen_all(playlist: &mut [Song], extra: u32) {
    todo!()
}
RS
mk /home/learner/lab/memory-and-ownership/exam/thermostat <<'RS'
struct Setting {
    room: String,
    celsius: i32,
}

fn warmer(setting: Setting) -> Setting {
    Setting { room: setting.room, celsius: setting.celsius + 2 }
}

fn main() {
    let day = Setting { room: String::from("kitchen"), celsius: 19 };
    let evening = warmer(day);
    println!("day: {} at {}", day.room, day.celsius);
    println!("evening: {} at {}", evening.room, evening.celsius);
}
RS
