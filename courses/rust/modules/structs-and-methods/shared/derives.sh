# the derivable-traits lesson's programs, one package each in /home/learner/lab/records
@include mk.sh
mk /home/learner/lab/records/card <<'RS'
struct Card {
    rank: u8,
    suit: char,
}

fn main() {
    let ace = Card { rank: 1, suit: 'S' };
    let copy = ace.clone();
    let king = Card {
        rank: 13,
        suit: 'S',
    };

    println!("{ace:?} == {copy:?}: {}", ace == copy);
    println!("{ace:?} == {king:?}: {}", ace == king);
    assert_eq!(ace, copy);
}
RS
mk /home/learner/lab/records/versions <<'RS'
struct Version {
    patch: u32,
    minor: u32,
    major: u32,
}

impl Version {
    fn new(major: u32, minor: u32, patch: u32) -> Self {
        Version {
            patch,
            minor,
            major,
        }
    }
}

fn main() {
    let mut versions = vec![
        Version::new(1, 2, 9),
        Version::new(0, 9, 0),
        Version::new(1, 10, 0),
        Version::new(1, 2, 10),
    ];
    versions.sort();
    for v in &versions {
        println!("{}.{}.{}", v.major, v.minor, v.patch);
    }
}
RS
mk /home/learner/lab/records/config <<'RS'
#[derive(Debug, Clone, Copy, PartialEq, Eq, Default)]
struct Config {
    name: String,
    retries: u32,
    ratio: f64,
}

fn main() {
    let base = Config {
        name: String::from("api"),
        ..Default::default()
    };
    let mut changed = base.clone();
    changed.retries = 3;

    println!("{base:?}");
    println!("{changed:?}");
    println!("same: {}", base == changed);
}
RS
