use std::collections::BTreeMap;

use crate::entry::{Category, Entry};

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
}
