use std::collections::BTreeMap;

use crate::entry::{Category, Entry};
use crate::money::format_amount;

/// The total spent in each category, in cents, in the order the categories are declared.
pub fn totals_by_category(entries: &[Entry]) -> BTreeMap<Category, u64> {
    let mut totals = BTreeMap::new();
    for entry in entries {
        *totals.entry(entry.category).or_insert(0) += entry.amount;
    }
    totals
}

/// The total spent in each month, `YYYY-MM`, in cents, the earliest month first.
pub fn totals_by_month(entries: &[Entry]) -> BTreeMap<String, u64> {
    let mut totals = BTreeMap::new();
    for entry in entries {
        *totals.entry(entry.date.year_month()).or_insert(0) += entry.amount;
    }
    totals
}

/// The text `report` prints: the totals by month, then by category, then the total of all.
pub fn report(entries: &[Entry]) -> String {
    if entries.is_empty() {
        return "no entries yet\n".to_string();
    }
    let mut text = String::from("by month\n");
    for (month, cents) in totals_by_month(entries) {
        text.push_str(&format!("  {:<9}  {:>9}\n", month, format_amount(cents)));
    }
    text.push_str("by category\n");
    for (category, cents) in totals_by_category(entries) {
        text.push_str(&format!(
            "  {:<9}  {:>9}\n",
            category.name(),
            format_amount(cents)
        ));
    }
    let mut total = 0;
    for entry in entries {
        total += entry.amount;
    }
    text.push_str(&format!("total        {:>9}\n", format_amount(total)));
    text
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::parse_file;

    #[test]
    fn totals_add_up() {
        let text = "2026-10-28,food,20.00,\n2026-11-01,rent,650.00,\n2026-11-03,food,12.50,\n";
        let entries = parse_file(text).unwrap();
        let by_category = totals_by_category(&entries);
        assert_eq!(by_category.get(&Category::Food), Some(&3250));
        assert_eq!(by_category.get(&Category::Fun), None);
        let by_month = totals_by_month(&entries);
        assert_eq!(by_month.get("2026-11"), Some(&66250));
    }

    #[test]
    fn no_entries_no_report() {
        assert_eq!(report(&[]), "no entries yet\n");
    }
}
