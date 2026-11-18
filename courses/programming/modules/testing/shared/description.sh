# the tests-as-a-description lesson's programs, one package each in /home/learner/lab/testing
@include mk.sh
mk /home/learner/lab/testing/savings <<'RS'
// a savings account; every amount is in cents
struct Account {
    balance: u32,
}

impl Account {
    fn new() -> Account {
        Account { balance: 0 }
    }

    fn deposit(&mut self, cents: u32) {
        self.balance += cents;
    }

    // takes money out, unless there is not enough in the account
    fn withdraw(&mut self, cents: u32) -> Result<(), String> {
        if cents > self.balance {
            return Err(String::from("not enough money in the account"));
        }
        self.balance -= cents;
        Ok(())
    }
}

fn main() {
    let mut account = Account::new();
    account.deposit(5000);
    for cents in [1200, 9000] {
        match account.withdraw(cents) {
            Ok(()) => println!("took out {cents}"),
            Err(message) => println!("could not take out {cents}: {message}"),
        }
    }
    println!("balance: {}", account.balance);
}
RS
mk /home/learner/lab/testing/progress <<'RS'
// a progress bar for a job of `total` steps, `done` of them finished
fn progress_bar(done: u32, total: u32) -> String {
    todo!()
}

fn main() {
    for done in 0..=4 {
        println!("{}", progress_bar(done, 4));
    }
}

#[test]
fn nothing_done_is_an_empty_bar() {
    assert_eq!(progress_bar(0, 4), "[----------]");
}

#[test]
fn everything_done_is_a_full_bar() {
    assert_eq!(progress_bar(4, 4), "[##########]");
}

#[test]
fn half_done_is_half_full() {
    assert_eq!(progress_bar(5, 10), "[#####-----]");
}

#[test]
fn a_part_of_a_tenth_does_not_count() {
    assert_eq!(progress_bar(2, 3), "[######----]");
}

#[test]
fn the_bar_is_always_ten_wide() {
    for done in 0..=7 {
        assert_eq!(progress_bar(done, 7).len(), 12, "with {} of 7 done", done);
    }
}

#[test]
#[should_panic(expected = "done is more than the total")]
fn more_done_than_the_total_is_a_mistake() {
    progress_bar(5, 4);
}
RS
