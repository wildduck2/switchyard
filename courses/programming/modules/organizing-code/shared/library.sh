# the library-and-binary lesson's packages in /home/learner/lab/organizing-code: a program with all its
# logic in main.rs, and a package whose library is done and whose main.rs is still to write. The library
# file is written only with a new package, so pressing Prepare again keeps the learner's work
@include mk.sh
mk /home/learner/lab/organizing-code/thermo_log <<'RS'
use std::process::ExitCode;

fn parse_readings(args: &[String]) -> Result<Vec<f64>, String> {
    let mut readings = Vec::new();
    for arg in args {
        match arg.parse::<f64>() {
            Ok(reading) => readings.push(reading),
            Err(_) => return Err(format!("not a reading: {arg}")),
        }
    }
    Ok(readings)
}

fn average(readings: &[f64]) -> f64 {
    let mut sum = 0.0;
    for reading in readings {
        sum += reading;
    }
    sum / readings.len() as f64
}

fn coldest(readings: &[f64]) -> Option<f64> {
    if readings.is_empty() {
        return None;
    }
    let mut low = readings[0];
    for reading in readings {
        if *reading < low {
            low = *reading;
        }
    }
    Some(low)
}

fn main() -> ExitCode {
    let args: Vec<String> = std::env::args().skip(1).collect();
    let readings = match parse_readings(&args) {
        Ok(readings) => readings,
        Err(message) => {
            eprintln!("thermo_log: {message}");
            return ExitCode::FAILURE;
        }
    };
    match coldest(&readings) {
        Some(low) => println!("average {:.1}, coldest {low}", average(&readings)),
        None => println!("no readings"),
    }
    ExitCode::SUCCESS
}
RS
if [ ! -e /home/learner/lab/organizing-code/marks/Cargo.toml ]; then
  mk /home/learner/lab/organizing-code/marks <<'RS'
fn main() {
    // read the marks from the arguments with marks::parse_marks, then print marks::summary,
    // or the error on standard error, ending with ExitCode::FAILURE
    todo!()
}
RS
  cat > /home/learner/lab/organizing-code/marks/src/lib.rs <<'RS'
/// Reads marks out of 100 from the program's arguments. There must be at least one, and each must be a
/// whole number from 0 to 100.
pub fn parse_marks(args: &[String]) -> Result<Vec<u32>, String> {
    if args.is_empty() {
        return Err(String::from("give at least one mark"));
    }
    let mut marks = Vec::new();
    for arg in args {
        let mark: u32 = match arg.parse() {
            Ok(number) => number,
            Err(_) => return Err(format!("not a mark out of 100: {arg}")),
        };
        if mark > 100 {
            return Err(format!("not a mark out of 100: {arg}"));
        }
        marks.push(mark);
    }
    Ok(marks)
}

/// One line about the marks: how many there are, the best, the average and its grade.
pub fn summary(marks: &[u32]) -> String {
    let mut best = 0;
    let mut sum = 0;
    for mark in marks {
        sum += mark;
        if *mark > best {
            best = *mark;
        }
    }
    let average = sum / marks.len() as u32;
    format!("count {}, best {best}, average {average}, grade {}", marks.len(), grade(average))
}

fn grade(mark: u32) -> char {
    if mark >= 90 {
        'A'
    } else if mark >= 80 {
        'B'
    } else if mark >= 70 {
        'C'
    } else {
        'F'
    }
}
RS
fi
