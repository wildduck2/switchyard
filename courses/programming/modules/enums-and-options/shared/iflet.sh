# the if-let-and-let-else lesson's programs, one package each in /home/learner/lab/enums-and-options
@include mk.sh
mk /home/learner/lab/enums-and-options/guest_list <<'RS'
fn seat_of(guests: &[&str], name: &str) -> Option<usize> {
    for position in 0..guests.len() {
        if guests[position] == name {
            return Some(position);
        }
    }
    None
}

fn ticket_line(guests: &[&str], name: &str) -> String {
    let Some(seat) = seat_of(guests, name);
    format!("{}: seat {}", name, seat + 1)
}

fn main() {
    let guests = ["Ben", "Ana", "Chen"];
    println!("{}", ticket_line(&guests, "Ana"));
    println!("{}", ticket_line(&guests, "Omar"));
    println!("{}", ticket_line(&guests, "Ben"));
}
RS
mk /home/learner/lab/enums-and-options/print_queue <<'RS'
fn main() {
    let mut jobs = vec!["letter.txt", "photo.png", "report.pdf"];
    jobs.push("ticket.pdf");
    while jobs.len() > 0 {
        let job = jobs.pop();
        println!("printing {}", job);
    }
    println!("jobs left: {}", jobs.len());
}
RS
