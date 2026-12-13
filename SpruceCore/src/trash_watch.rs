//! Pure set-diff behind the Trash monitor: which `.app` bundles newly appeared.

use std::collections::HashSet;

pub fn new_application_entries(previous: &[String], current: &[String], ignoring: &[String]) -> Vec<String> {
    let prev: HashSet<&String> = previous.iter().collect();
    let ign: HashSet<&String> = ignoring.iter().collect();
    let mut out: Vec<String> = current
        .iter()
        .filter(|n| !prev.contains(n) && !ign.contains(n) && n.to_lowercase().ends_with(".app"))
        .cloned()
        .collect();
    out.sort();
    out.dedup();
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn v(items: &[&str]) -> Vec<String> {
        items.iter().map(|s| s.to_string()).collect()
    }

    #[test]
    fn detects_new_apps_only() {
        assert_eq!(new_application_entries(&v(&["a.txt"]), &v(&["a.txt", "Foo.app", "b.txt"]), &[]), v(&["Foo.app"]));
        assert!(new_application_entries(&v(&["Foo.app"]), &v(&["Foo.app"]), &[]).is_empty());
        assert_eq!(new_application_entries(&[], &v(&["BAR.APP"]), &[]), v(&["BAR.APP"]));
        assert!(new_application_entries(&[], &v(&["Foo.app"]), &v(&["Foo.app"])).is_empty());
    }
}
