# the oop-patterns lesson's packages, one library each in /home/learner/lab/crates, made only
# when missing, so a second run changes nothing
@include lib.sh
if [ ! -e /home/learner/lab/crates/statepost/src/lib.rs ]; then
  lib /home/learner/lab/crates/statepost
  cat > /home/learner/lab/crates/statepost/src/lib.rs <<'RS'
//! A blog post that goes from draft to review to published, as a state pattern: the post holds a
//! state object, and each state decides what its methods do.

pub struct Post {
    state: Option<Box<dyn State>>,
    content: String,
}

impl Default for Post {
    fn default() -> Post {
        Post::new()
    }
}

impl Post {
    pub fn new() -> Post {
        Post {
            state: Some(Box::new(Draft {})),
            content: String::new(),
        }
    }

    pub fn add_text(&mut self, text: &str) {
        self.content.push_str(text);
    }

    pub fn content(&self) -> &str {
        self.state.as_ref().unwrap().content(self)
    }

    /// The state the post is in: "draft", "pending review" or "published".
    pub fn status(&self) -> &'static str {
        self.state.as_ref().unwrap().status()
    }

    pub fn request_review(&mut self) {
        if let Some(s) = self.state.take() {
            self.state = Some(s.request_review())
        }
    }

    pub fn approve(&mut self) {
        if let Some(s) = self.state.take() {
            self.state = Some(s.approve())
        }
    }

    /// Sends a post that is waiting for review back to draft.
    pub fn reject(&mut self) {
        todo!()
    }
}

trait State {
    fn request_review(self: Box<Self>) -> Box<dyn State>;
    fn approve(self: Box<Self>) -> Box<dyn State>;
    fn status(&self) -> &'static str;

    fn content<'a>(&self, _post: &'a Post) -> &'a str {
        ""
    }
}

struct Draft {}

impl State for Draft {
    fn request_review(self: Box<Self>) -> Box<dyn State> {
        Box::new(PendingReview {})
    }

    fn approve(self: Box<Self>) -> Box<dyn State> {
        self
    }

    fn status(&self) -> &'static str {
        "draft"
    }
}

struct PendingReview {}

impl State for PendingReview {
    fn request_review(self: Box<Self>) -> Box<dyn State> {
        self
    }

    fn approve(self: Box<Self>) -> Box<dyn State> {
        Box::new(Published {})
    }

    fn status(&self) -> &'static str {
        "pending review"
    }
}

struct Published {}

impl State for Published {
    fn request_review(self: Box<Self>) -> Box<dyn State> {
        self
    }

    fn approve(self: Box<Self>) -> Box<dyn State> {
        self
    }

    fn status(&self) -> &'static str {
        "published"
    }

    fn content<'a>(&self, post: &'a Post) -> &'a str {
        &post.content
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/typepost/src/lib.rs ]; then
  lib /home/learner/lab/crates/typepost
  cat > /home/learner/lab/crates/typepost/src/lib.rs <<'RS'
//! A blog post whose states are types: a `DraftPost` takes text, a `PendingReviewPost` waits for
//! review, and only a published `Post` has content to read.

pub struct Post {
    content: String,
}

pub struct DraftPost {
    content: String,
}

impl Post {
    // `new` returns a draft, not a `Post`, which Clippy warns about
    #[allow(clippy::new_ret_no_self)]
    pub fn new() -> DraftPost {
        DraftPost {
            content: String::new(),
        }
    }

    pub fn content(&self) -> &str {
        &self.content
    }
}

impl DraftPost {
    pub fn add_text(&mut self, text: &str) {
        self.content.push_str(text);
    }

    pub fn request_review(self) -> PendingReviewPost {
        PendingReviewPost {
            content: self.content,
        }
    }
}

pub struct PendingReviewPost {
    content: String,
}

impl PendingReviewPost {
    pub fn approve(self) -> Post {
        Post {
            content: self.content,
        }
    }
}
RS
fi
if [ ! -e /home/learner/lab/crates/averaged/src/lib.rs ]; then
  lib /home/learner/lab/crates/averaged
  cat > /home/learner/lab/crates/averaged/src/lib.rs <<'RS'
//! A list of numbers that keeps its average up to date, as the Book's `AveragedCollection` does.

#[derive(Default)]
pub struct AveragedCollection {
    list: Vec<i32>,
    average: f64,
}

impl AveragedCollection {
    pub fn new() -> AveragedCollection {
        AveragedCollection {
            list: Vec::new(),
            average: 0.0,
        }
    }

    pub fn add(&mut self, value: i32) {
        self.list.push(value);
        self.update_average();
    }

    pub fn remove(&mut self) -> Option<i32> {
        let result = self.list.pop();
        match result {
            Some(value) => {
                self.update_average();
                Some(value)
            }
            None => None,
        }
    }

    pub fn average(&self) -> f64 {
        self.average
    }

    fn update_average(&mut self) {
        let total: i32 = self.list.iter().sum();
        self.average = total as f64 / self.list.len() as f64;
    }
}
RS
fi
