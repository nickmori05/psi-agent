/// Deterministic, model-free browser commands.
///
/// This is intentionally strict: only a single, unambiguous command is
/// accepted. Everything else falls through to the normal agent loop.
#[derive(Debug, Clone, PartialEq)]
pub enum FastCommand {
    Navigate(String),
    Back,
    Forward,
    Reload,
    Scroll(f64),
    NewTab,
    ListTabs,
}

const CHAT_TASK_MARKER_PREFIX: &str = "[Psi Chat task id: ";

pub fn task_marker_id(text: &str) -> Option<String> {
    text.lines().find_map(|line| {
        line.trim()
            .strip_prefix(CHAT_TASK_MARKER_PREFIX)?
            .strip_suffix(']')
            .map(str::trim)
            .filter(|id| !id.is_empty())
            .map(str::to_string)
    })
}

pub fn strip_task_marker(text: &str) -> String {
    text.lines()
        .filter(|line| !line.trim_start().starts_with(CHAT_TASK_MARKER_PREFIX))
        .collect::<Vec<_>>()
        .join("\n")
        .trim()
        .to_string()
}

pub fn parse_task(task: &str) -> Option<FastCommand> {
    let clean = strip_task_marker(task);
    let text = clean.trim().trim_end_matches(['.', '!']).trim();
    if text.is_empty() || text.lines().count() > 1 {
        return None;
    }
    let collapsed = text.split_whitespace().collect::<Vec<_>>().join(" ");
    let lower = collapsed.to_lowercase();

    match lower.as_str() {
        "back" | "go back" => return Some(FastCommand::Back),
        "forward" | "go forward" => return Some(FastCommand::Forward),
        "reload" | "refresh" => return Some(FastCommand::Reload),
        "scroll down" => return Some(FastCommand::Scroll(700.0)),
        "scroll down a bit" => return Some(FastCommand::Scroll(300.0)),
        "scroll down a lot" => return Some(FastCommand::Scroll(1400.0)),
        "scroll up" => return Some(FastCommand::Scroll(-700.0)),
        "scroll up a bit" => return Some(FastCommand::Scroll(-300.0)),
        "scroll up a lot" => return Some(FastCommand::Scroll(-1400.0)),
        "page down" => return Some(FastCommand::Scroll(900.0)),
        "page up" => return Some(FastCommand::Scroll(-900.0)),
        "new tab" | "open a new tab" | "open new tab" => return Some(FastCommand::NewTab),
        "list tabs" | "show tabs" => return Some(FastCommand::ListTabs),
        _ => {}
    }

    for prefix in ["go to ", "navigate to ", "open ", "visit "] {
        if lower.starts_with(prefix) {
            let target = collapsed[prefix.len()..].trim();
            if url_like(target) {
                return Some(FastCommand::Navigate(target.to_string()));
            }
            return None;
        }
    }

    if url_like(&collapsed) {
        return Some(FastCommand::Navigate(collapsed));
    }
    None
}

fn url_like(value: &str) -> bool {
    if value.is_empty() || value.chars().any(char::is_whitespace) {
        return false;
    }
    if value.contains("://") {
        return true;
    }
    let without_fragment = value.split(['#', '?']).next().unwrap_or(value);
    let authority = without_fragment.split('/').next().unwrap_or(without_fragment);
    let host = authority.split(':').next().unwrap_or(authority);
    if host.eq_ignore_ascii_case("localhost") {
        return true;
    }
    if host.starts_with("www.") {
        return true;
    }
    if host.split('.').all(|part| part.chars().all(|ch| ch.is_ascii_digit())) && host.contains('.') {
        return true;
    }
    let mut parts = host.split('.');
    let Some(last) = parts.next_back() else {
        return false;
    };
    parts.next().is_some()
        && last.len() >= 2
        && last.chars().all(|ch| ch.is_ascii_alphabetic())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn strips_psi_chat_marker() {
        let task = "open example.com\n\n[Psi Chat task id: abc123]";
        assert_eq!(strip_task_marker(task), "open example.com");
        assert_eq!(task_marker_id(task).as_deref(), Some("abc123"));
        assert_eq!(parse_task(task), Some(FastCommand::Navigate("example.com".into())));
    }

    #[test]
    fn parses_common_commands() {
        assert_eq!(parse_task("go to https://example.com"), Some(FastCommand::Navigate("https://example.com".into())));
        assert_eq!(parse_task("go back"), Some(FastCommand::Back));
        assert_eq!(parse_task("refresh"), Some(FastCommand::Reload));
        assert_eq!(parse_task("scroll down a bit"), Some(FastCommand::Scroll(300.0)));
        assert_eq!(parse_task("open a new tab"), Some(FastCommand::NewTab));
        assert_eq!(parse_task("list tabs"), Some(FastCommand::ListTabs));
    }

    #[test]
    fn rejects_complex_tasks() {
        assert_eq!(parse_task("open example.com and click login"), None);
        assert_eq!(parse_task("scroll down\nand then click the button"), None);
        assert_eq!(parse_task("check my email"), None);
        assert_eq!(parse_task(""), None);
    }
}
