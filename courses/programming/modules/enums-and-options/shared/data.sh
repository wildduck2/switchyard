# the enums-that-carry-data lesson's programs, one package each in /home/learner/lab/enums-and-options
@include mk.sh
mk /home/learner/lab/enums-and-options/departure_board <<'RS'
enum Departure {
    OnTime,
    Delayed,
    Cancelled,
}

impl Departure {
    fn describe(&self) -> String {
        match self {
            Departure::OnTime => String::from("on time"),
            Departure::Delayed => String::from("delayed"),
            Departure::Cancelled => String::from("cancelled"),
        }
    }
}

fn main() {
    let board = [
        ("07:50", Departure::OnTime),
        ("08:10", Departure::Delayed),
        ("08:25", Departure::Cancelled),
        ("08:45", Departure::Delayed),
    ];
    for (time, departure) in board {
        println!("{} {}", time, departure.describe());
    }
}
RS
mk /home/learner/lab/enums-and-options/bank_statement <<'RS'
enum Transaction {
    Deposit(i64),
    Withdrawal(i64),
    Fee { amount: i64, reason: String },
}

// the balance after one transaction; a fee also prints a line that says what it was for
fn apply(balance: i64, transaction: Transaction) -> i64 {
    todo!()
}

fn main() {
    let transactions = [
        Transaction::Deposit(5000),
        Transaction::Withdrawal(1200),
        Transaction::Fee { amount: 150, reason: String::from("card replacement") },
        Transaction::Deposit(800),
    ];
    let mut balance = 0;
    for transaction in transactions {
        balance = apply(balance, transaction);
        println!("balance: {} cents", balance);
    }
}
RS
