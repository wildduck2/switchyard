# the exam's programs, one package each in /home/learner/lab/structs/exam
@include mk.sh
mk /home/learner/lab/structs/exam/playlist <<'RS'
struct Song {
    title: String,
    seconds: u32,
}

impl Song {
    // a song some minutes and seconds long, kept as seconds only
    fn new(title: &str, minutes: u32, seconds: u32) -> Self {
        todo!()
    }
}

struct Playlist {
    songs: Vec<Song>,
}

impl Playlist {
    fn new() -> Self {
        Self { songs: Vec::new() }
    }

    // adds a song at the end
    fn add(&mut self, song: Song) {
        todo!()
    }

    // the length of all the songs together as (minutes, seconds), with seconds below 60
    fn length(&self) -> (u32, u32) {
        todo!()
    }
}

fn main() {
    let mut road_trip = Playlist::new();
    road_trip.add(Song::new("Overture", 3, 45));
    road_trip.add(Song::new("Long Road", 5, 30));
    road_trip.add(Song::new("Home", 2, 50));

    let (minutes, seconds) = road_trip.length();
    println!("{} songs, {}:{:02}", road_trip.songs.len(), minutes, seconds);
    for song in &road_trip.songs {
        println!("{} ({} s)", song.title, song.seconds);
    }
}
RS
mk /home/learner/lab/structs/exam/garden <<'RS'
struct Plant {
    name: String,
    height_cm: u32,
    watered: bool,
}

impl Plant {
    fn grow(&self, cm: u32) {
        self.height_cm += cm;
    }

    fn water(&mut self) {
        watered = true;
    }

    fn describe(&self) -> String {
        format!("{}: {} cm, watered: {}", self.name, self.height_cm, self.watered)
    }
}

fn main() {
    let tomato = Plant {
        name: "tomato",
        height_cm: 30,
    };
    tomato.water();
    tomato.grow(5);

    println!("{}", tomato.describe);
}
RS
mk /home/learner/lab/structs/exam/car_park <<'RS'
// write the CarPark struct and its impl block here

fn main() {
    let mut station = CarPark::new(2);
    println!("arrive: {}", station.arrive());
    println!("arrive: {}", station.arrive());
    println!("arrive: {}", station.arrive());
    println!("free: {}", station.free());
    println!("leave: {}", station.leave());
    println!("leave: {}", station.leave());
    println!("leave: {}", station.leave());
    println!("{:?}", station);
    println!("empty again: {}", station == CarPark::new(2));
}
RS
