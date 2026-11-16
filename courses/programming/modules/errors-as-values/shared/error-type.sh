# the your-own-error-type lesson's packages, one each in /home/learner/lab/errors-as-values
@include mk.sh
@include lib.sh
mk /home/learner/lab/errors-as-values/loans <<'RS'
// every way borrowing a book can fail
#[derive(Debug, PartialEq)]
enum LoanError {
    NoSuchBook,
    AllOnLoan,
    TooManyLoans { limit: u32 },
    CardBlocked,
}

impl LoanError {
    // the error in words a library member understands
    fn message(&self) -> String {
        match self {
            LoanError::NoSuchBook => String::from("the library has no book with that title"),
            LoanError::AllOnLoan => String::from("every copy is out; you can reserve one"),
            LoanError::TooManyLoans { limit } => {
                format!("you can borrow at most {limit} books at once")
            }
        }
    }
}

const LOAN_LIMIT: u32 = 3;

// how many copies of a title are on the shelf, or None when the library does not have it
fn copies_on_shelf(title: &str) -> Option<u32> {
    match title {
        "Dune" => Some(2),
        "Emma" => Some(0),
        "Ulysses" => Some(1),
        _ => None,
    }
}

// lends one copy of `title` to a member who has `on_loan` books already, and gives back how
// many they have after it
fn borrow(title: &str, on_loan: u32, blocked: bool) -> Result<u32, LoanError> {
    if blocked {
        return Err(LoanError::CardBlocked);
    }
    if on_loan >= LOAN_LIMIT {
        return Err(LoanError::TooManyLoans { limit: LOAN_LIMIT });
    }
    let Some(copies) = copies_on_shelf(title) else {
        return Err(LoanError::NoSuchBook);
    };
    if copies == 0 {
        return Err(LoanError::AllOnLoan);
    }
    Ok(on_loan + 1)
}

fn main() {
    // a title, how many books the member has already, and whether their card is blocked
    let requests = [
        ("Dune", 0, false),
        ("Emma", 1, false),
        ("Moby-Dick", 1, false),
        ("Ulysses", 3, false),
        ("Dune", 1, true),
    ];

    for (title, on_loan, blocked) in requests {
        match borrow(title, on_loan, blocked) {
            Ok(loans) => println!("{title}: lent, you now have {loans}"),
            Err(error) => println!("{title}: {}", error.message()),
        }
    }
}
RS
if [ ! -e /home/learner/lab/errors-as-values/tickets/src/lib.rs ]; then
  lib /home/learner/lab/errors-as-values/tickets
  cat > /home/learner/lab/errors-as-values/tickets/src/lib.rs <<'RS'
// every way a typed number of tickets can be wrong
#[derive(Debug, PartialEq)]
pub enum QuantityError {
    // nothing was typed, or only spaces
    Empty,
    // a character that is not one of the digits 0 to 9, such as '-' or '.'
    NotADigit(char),
    // a number, but not from 1 to 20
    OutOfRange,
}

impl QuantityError {
    // the error in words a customer understands
    pub fn message(&self) -> String {
        match self {
            QuantityError::Empty => String::from("type how many tickets you want"),
            QuantityError::NotADigit(c) => format!("use only the digits 0 to 9, not {c:?}"),
            QuantityError::OutOfRange => String::from("one order can have 1 to 20 tickets"),
        }
    }
}

// the number of tickets in `text`: a whole number from 1 to 20, with spaces around it allowed
pub fn parse_quantity(text: &str) -> Result<u32, QuantityError> {
    todo!("check the rules in order, and give back the first error, or Ok with the number")
}
RS
fi
