# the reading-and-changing-fields lesson's programs, one package each in /home/learner/lab/structs
@include mk.sh
mk /home/learner/lab/structs/savings <<'RS'
struct Account {
    owner: String,
    balance: i64,
}

fn deposit(account: &Account, amount: i64) {
    account.balance += amount;
}

fn withdraw(account: &Account, amount: i64) {
    account.balance -= amount;
}

fn main() {
    let savings = Account {
        owner: String::from("Sam"),
        balance: 200,
    };
    deposit(&savings, 50);
    withdraw(&savings, 80);
    deposit(&savings, 15);

    println!("{} has {}", savings.owner, savings.balance);
}
RS
mk /home/learner/lab/structs/print_jobs <<'RS'
struct PrintJob {
    pages: u32,
    copies: u32,
    colour: bool,
    double_sided: bool,
}

fn sheets(job: &PrintJob) -> u32 {
    let mut per_copy = job.pages;
    if job.double_sided {
        // two pages fit on one sheet, and an odd last page still needs a sheet
        per_copy = (job.pages + 1) / 2;
    }
    per_copy * job.copies
}

fn describe(job: &PrintJob) -> String {
    format!(
        "pages: {}, copies: {}, colour: {}, double-sided: {}, sheets: {}",
        job.pages,
        job.copies,
        job.colour,
        job.double_sided,
        sheets(job)
    )
}

fn main() {
    let report = PrintJob {
        pages: 12,
        copies: 3,
        colour: false,
        double_sided: true,
    };
    // make draft here: the same as report, but only 1 copy
    // make handout here: the same as report, but 2 pages, in colour

    println!("{}", describe(&report));
    println!("{}", describe(&draft));
    println!("{}", describe(&handout));
}
RS
