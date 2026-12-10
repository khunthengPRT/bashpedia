//! Bashpedia: Ctrl+R for bash, with history plus a dictionary of common commands.
use crossterm::event::{self, DisableBracketedPaste, EnableBracketedPaste, Event, KeyCode::*, KeyModifiers};
use crossterm::style::{Attribute, Color, Print, ResetColor, SetAttribute, SetForegroundColor};
use crossterm::{cursor::MoveTo, execute, queue, terminal::*};
use std::io::{self, ErrorKind, IsTerminal, Read, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::{cell::Cell, cmp::Reverse, collections::HashSet, env, fs, path::{Path, PathBuf}, process::ExitCode};

const DATA: &str = include_str!("../data/commands.tsv");

/// `tool` is empty for history and saved commands; `desc` is empty for syntax rows.
struct Entry { tool: String, cmd: String, desc: String, low_cmd: String, low_desc: String, saved: Cell<bool> }

impl Entry {
    fn new(tool: &str, cmd: &str, desc: &str) -> Self {
        Self { tool: tool.into(), cmd: cmd.into(), desc: desc.into(), low_cmd: cmd.to_lowercase(), low_desc: desc.to_lowercase(), saved: Cell::new(false) }
    }

    /// Higher is better; `None` means no match.
    fn score(&self, term: &str) -> Option<u32> {
        let at_word = |(i, _)| !self.low_cmd[..i].ends_with(char::is_alphanumeric);
        // "dkr" finds "docker": same first letter, the rest in order
        let fuzzy = |word: &str| {
            let mut chars = word.chars();
            word.chars().next() == term.chars().next() && term.chars().all(|t| chars.any(|c| c == t))
        };
        if self.tool == term || self.saved.get() && self.low_cmd.split_whitespace().any(|w| w == term) { Some(4) }
        else if self.low_cmd.match_indices(term).any(at_word) { Some(3) }
        else if self.low_cmd.contains(term) { Some(2) }
        else if self.low_desc.contains(term) { Some(1) }
        else { self.low_cmd.split_whitespace().any(fuzzy).then_some(0) }
    }
}

/// Splits the data file into syntax rows and commands.
fn bookmarks() -> (Vec<Entry>, Vec<Entry>) {
    DATA.lines().map(|l| {
        let mut f = l.splitn(3, '\t').map(|s| s.trim_end_matches('\r'));
        let mut next = || f.next().unwrap_or("");
        Entry::new(next(), next(), next())
    }).partition(|e| e.desc.is_empty())
}

/// Parses `history` output: newest first, without duplicates.
fn history(text: &str) -> Vec<Entry> {
    let (mut cmds, mut n): (Vec<String>, u64) = (vec![], 0);
    for line in text.lines() {
        if cmds.is_empty() { n = line.trim_start().split([' ', '*']).next().and_then(|s| s.parse().ok()).unwrap_or(0); }
        // Bash prints "%5d  cmd" ("* " if edited); anything else continues the previous command
        let cmd = line.strip_prefix(&format!("{n:>5}")).and_then(|l| l.strip_prefix("  ").or(l.strip_prefix("* ")));
        match (cmd, cmds.last_mut()) {
            (Some(cmd), _) => { n += 1; cmds.push(cmd.into()) }
            (_, Some(prev)) => { prev.push('\n'); prev.push_str(line) } // multi-line command
            _ => {}
        }
    }
    let mut seen = HashSet::new();
    cmds.iter().rev().filter(|c| seen.insert(*c)).map(|c| Entry::new("", c, "")).collect()
}

/// The user's own bookmarks file; each line is `command[TAB description]`.
fn saved_path() -> PathBuf {
    let data = env::var_os("XDG_DATA_HOME").filter(|d| !d.is_empty()).map(PathBuf::from);
    data.unwrap_or_else(|| PathBuf::from(env::var_os("HOME").unwrap_or_default()).join(".local/share")).join("bashpedia/bookmarks.tsv")
}

/// Adds saved commands, replacing the same command in history.
fn add_saved(entries: &mut Vec<Entry>, text: &str) {
    for line in text.lines() {
        let (cmd, desc) = line.split_once('\t').unwrap_or((line, ""));
        if cmd.trim().is_empty() { continue; }
        let new = Entry::new("", cmd, desc);
        new.saved.set(true);
        match entries.iter_mut().find(|e| e.cmd == cmd) { Some(e) => *e = new, None => entries.push(new) }
    }
}

/// Saves a command, or removes a saved one, keeping every other line of the file.
fn toggle(path: &Path, e: &Entry) -> io::Result<()> {
    if !e.tool.is_empty() { return Err(io::Error::other("it is built in")); }
    if e.cmd.contains(char::is_control) { return Err(io::Error::other("it has several lines or a tab")); }
    let old = match fs::read_to_string(path) { Err(e) if e.kind() == ErrorKind::NotFound => String::new(), read => read? };
    let mut lines: Vec<_> = old.lines().filter(|l| l.split('\t').next() != Some(&e.cmd)).collect();
    let new = format!("{}\t{}", e.cmd, e.desc);
    if !e.saved.get() { lines.push(&new); }
    if let Some(dir) = path.parent() { fs::create_dir_all(dir)?; }
    let mut file = fs::OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(path)?;
    file.write_all(lines.iter().map(|l| format!("{l}\n")).collect::<String>().as_bytes())?;
    e.saved.set(!e.saved.get());
    Ok(())
}

/// Entries matching every word of the query, best first.
fn rank<'a>(entries: &'a [Entry], query: &str) -> Vec<&'a Entry> {
    let query = query.to_lowercase();
    let score = |e: &Entry| query.split_whitespace().map(|t| e.score(t)).sum::<Option<u32>>();
    let mut hits: Vec<_> = entries.iter().filter_map(|e| Some((score(e)?, e))).collect();
    hits.sort_by_key(|h| Reverse(h.0));
    hits.into_iter().map(|h| h.1).collect()
}

/// Restores the terminal when dropped, even on panic.
struct Screen;
impl Drop for Screen {
    fn drop(&mut self) {
        if io::stdin().is_terminal() { let _ = execute!(io::stderr(), DisableBracketedPaste); }
        let _ = execute!(io::stderr(), EnableLineWrap, LeaveAlternateScreen);
        let _ = disable_raw_mode();
    }
}

fn draw(query: &str, hits: &[&Entry], sel: usize, syntax: &[Entry], msg: &str) -> io::Result<()> {
    let (w, h) = size()?;
    let clip = |s: &str, n: usize| -> String { s.chars().take(n).map(|c| if c.is_control() { ' ' } else { c }).collect() };
    let (w, rows) = (w as usize, h.saturating_sub(2).max(1) as usize);
    let mut out = vec![];
    queue!(out, Clear(ClearType::All))?;
    let top = sel.saturating_sub(rows - 1);
    for (i, e) in hits.iter().enumerate().skip(top).take(rows) {
        let mark = if !e.tool.is_empty() { "* " } else if e.saved.get() { "+ " } else { "  " };
        let cmd = clip(&format!("{mark}{:<46} ", e.cmd), w);
        let desc = if e.desc.is_empty() { String::new() } else { clip(&format!("# {}", e.desc), w - cmd.chars().count()) };
        queue!(out, MoveTo(0, (i - top + 1) as u16))?;
        if i == sel { queue!(out, SetAttribute(Attribute::Reverse))?; }
        queue!(out, Print(cmd), SetForegroundColor(Color::DarkCyan), Print(desc), ResetColor, SetAttribute(Attribute::Reset))?;
    }
    let word = |t: &str| syntax.iter().find(|s| s.tool == t);
    let help = hits.get(sel).and_then(|e| word(&e.tool).or_else(|| e.cmd.split_whitespace().find_map(word)));
    let hint = help.map_or("Enter insert, Ctrl+S save/remove, Esc cancel".into(), |s| format!("Syntax: {}", s.cmd));
    if h > 2 {
        let note = clip(if msg.is_empty() { &hint } else { msg }, w);
        queue!(out, MoveTo(0, h - 1), SetForegroundColor(Color::Yellow), Print(note), ResetColor)?;
    }
    let prompt = clip(&format!("> {query}"), w);
    queue!(out, MoveTo(0, 0), Print(&prompt))?;
    io::stderr().write_all(&out)
}

fn run(entries: &[Entry], syntax: &[Entry], saved: &Path, mut query: String) -> io::Result<Option<String>> {
    enable_raw_mode()?;
    let _screen = Screen;
    execute!(io::stderr(), EnterAlternateScreen, DisableLineWrap)?;
    // Run directly: a pasted newline must not exit and run the rest. Under Ctrl+R, bash already did this.
    if io::stdin().is_terminal() { execute!(io::stderr(), EnableBracketedPaste)?; }
    let (mut hits, mut sel, mut msg) = (rank(entries, &query), 0, String::new());
    loop {
        draw(&query, &hits, sel, syntax, &msg)?;
        let (old, event) = (query.clone(), event::read()?);
        msg.clear();
        match event {
            Event::Paste(s) => query += &s,
            Event::Key(k) => match (k.code, k.modifiers - KeyModifiers::SHIFT) {
                (Esc, _) | (Char('c' | 'g'), KeyModifiers::CONTROL) => return Ok(None),
                (Enter | Tab, _) => if let Some(e) = hits.get(sel) { return Ok(Some(e.cmd.clone())) },
                (Up, _) | (Char('p'), KeyModifiers::CONTROL) => sel = sel.saturating_sub(1),
                (Down, _) | (Char('n' | 'r'), KeyModifiers::CONTROL) => sel = (sel + 1).min(hits.len().saturating_sub(1)),
                (Char('s'), KeyModifiers::CONTROL) => if let Some(e) = hits.get(sel) {
                    msg = match toggle(saved, e) {
                        Ok(()) => if e.saved.get() { "Saved" } else { "Removed" }.into(),
                        Err(err) => format!("Cannot save: {err}"),
                    }
                },
                (Char('u'), KeyModifiers::CONTROL) => query.clear(),
                (Backspace, _) => { query.pop(); }
                (Char(c), KeyModifiers::NONE) => query.push(c),
                _ => {}
            },
            _ => {}
        }
        if query != old { hits = rank(entries, &query); sel = 0; }
    }
}

fn main() -> ExitCode {
    let mut input = vec![];
    if !io::stdin().is_terminal() { let _ = io::stdin().read_to_end(&mut input); }
    let (syntax, commands) = bookmarks();
    let mut entries = history(&String::from_utf8_lossy(&input));
    let path = saved_path();
    add_saved(&mut entries, &String::from_utf8_lossy(&fs::read(&path).unwrap_or_default()));
    entries.extend(commands);
    let query = env::args_os().nth(1).unwrap_or_default().to_string_lossy().into_owned();
    match run(&entries, &syntax, &path, query) {
        Ok(Some(cmd)) => { println!("{cmd}"); ExitCode::SUCCESS }
        Ok(None) => ExitCode::FAILURE,
        Err(e) => { eprintln!("bashpedia: {e}"); ExitCode::FAILURE }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_tool_has_one_syntax_row_and_ten_commands() {
        let (syntax, cmds) = bookmarks();
        assert_eq!(cmds.len(), syntax.len() * 10);
        for s in &syntax { assert_eq!(cmds.iter().filter(|c| c.tool == s.tool).count(), 10, "{}", s.tool); }
        assert_eq!(cmds.iter().map(|c| &c.cmd).collect::<HashSet<_>>().len(), cmds.len());
    }

    #[test]
    fn ranking() {
        let (_, cmds) = bookmarks();
        assert!(rank(&cmds, "GREP")[..10].iter().all(|e| e.tool == "grep"));
        assert_eq!(rank(&cmds, "docker ps")[0].cmd, "docker ps -a");
        assert_eq!(rank(&cmds, "dkr")[0].tool, "docker");
        assert_eq!(rank(&cmds, "zombie")[0].tool, "ps");
        assert!(rank(&cmds, "qqqq").is_empty());
    }

    #[test]
    fn history_is_newest_first_unique_and_multiline() {
        let h = history("    8  ls\n    9* echo 'a\n 10 b'\n   10  ls\n");
        assert_eq!(h.iter().map(|e| e.cmd.as_str()).collect::<Vec<_>>(), ["ls", "echo 'a\n 10 b'"]);
    }

    #[test]
    fn saving_and_removing_keeps_other_lines() {
        use std::os::unix::fs::PermissionsExt;
        let dir = env::temp_dir().join(format!("bashpedia-test-{}", std::process::id()));
        let (path, cmd) = (dir.join("new/bookmarks.tsv"), Entry::new("", "make", ""));
        toggle(&path, &cmd).unwrap();
        assert_eq!(fs::metadata(&path).unwrap().permissions().mode() & 0o777, 0o600);
        fs::write(&path, "a b\tkeep\nmake\t").unwrap(); // hand-edited: no final newline
        let mut entries = history("    1  make\n    2  ls\n");
        add_saved(&mut entries, &fs::read_to_string(&path).unwrap());
        assert_eq!(entries.iter().map(|e| (e.cmd.as_str(), e.saved.get())).collect::<Vec<_>>(), [("ls", false), ("make", true), ("a b", true)]);
        toggle(&path, &cmd).unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "a b\tkeep\n");
        assert!(toggle(&path, &Entry::new("", "a\nb", "")).is_err() && toggle(&path, &Entry::new("ls", "ls", "")).is_err());
        fs::remove_dir_all(dir).unwrap();
    }
}
