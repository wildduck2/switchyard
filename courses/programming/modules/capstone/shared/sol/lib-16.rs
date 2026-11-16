//! A budget tracker: the money you spend, one entry a line in a text file, with commands to add,
//! list and remove entries and a report of where the money went.
#![warn(missing_docs)]

/// The commands, from the words typed after `budget` to the text it prints.
pub mod commands;
/// Entries, and the categories and dates in them.
pub mod entry;
/// Amounts of money, kept in cents, and how they are written.
pub mod money;
/// Totals by month and by category, and the report that shows them.
pub mod report;
/// Reading entries from the file and writing them back.
pub mod store;
