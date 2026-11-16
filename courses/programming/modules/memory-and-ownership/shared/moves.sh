# the ownership-and-moves lesson's programs, one package each in /home/learner/lab/memory-and-ownership
@include mk.sh
mk /home/learner/lab/memory-and-ownership/library_loan <<'RS'
fn main() {
    let title = String::from("The Hobbit");
    let mut loans = Vec::new();
    loans.push(title);
    println!("lent out: {title}");
    println!("{} book on loan", loans.len());
}
RS
mk /home/learner/lab/memory-and-ownership/playlist <<'RS'
fn main() {
    let playlist = vec![String::from("Intro"), String::from("Blue Moon"), String::from("Outro")];
    for song in playlist {
        println!("playing {song}");
    }
    println!("played {} songs", playlist.len());
}
RS
