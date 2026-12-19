//! Bashpedia: Ctrl+R for bash, with history plus a dictionary of common commands.
use crossterm::event::{self, DisableBracketedPaste, EnableBracketedPaste, Event, KeyCode::*, KeyModifiers};
use crossterm::style::{Attribute, Color, Print, ResetColor, SetAttribute, SetForegroundColor};
use crossterm::{cursor::MoveTo, execute, queue, terminal::*};
use std::io::{self, ErrorKind, IsTerminal, Read, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::{cell::Cell, cmp::Reverse, collections::{HashMap, HashSet}, env, fs, path::{Path, PathBuf}, process::ExitCode};

const DATA: &str = include_str!("../data/commands.tsv");
/// Uppercase words in commands that are real text, not placeholders.
const LITERALS: [&str; 8] = ["NR", "NF", "END", "HEAD", "MEM", "CPU", "PERCENT_MEM", "PERCENT_CPU"];
const ARM: &str = "Press Ctrl+D again to delete from history";

/// `tool` is empty for history and saved commands; `desc` is empty for syntax rows; `gone` was deleted with Ctrl+D.
struct Entry { tool: String, cmd: String, desc: String, low_cmd: String, low_desc: String, saved: Cell<bool>, gone: Cell<bool>, uses: u32 }

/// Lowercase with the same number of chars, so match positions stay valid.
fn lower(s: &str) -> String { s.chars().map(|c| c.to_lowercase().next().unwrap_or(c)).collect() }

impl Entry {
    fn new(tool: &str, cmd: &str, desc: &str) -> Self {
        Self { tool: tool.into(), cmd: cmd.into(), desc: desc.into(), low_cmd: lower(cmd), low_desc: lower(desc), saved: Cell::new(false), gone: Cell::new(false), uses: 0 }
    }

    /// Higher is better, with the char positions that matched (description positions follow the command's); `None` means no match.
    fn score(&self, term: &str) -> Option<(u32, Vec<usize>)> {
        let (cmd, n) = (&self.low_cmd, term.chars().count());
        let span = |s: &str, i: usize, offset: usize| { let start = s[..i].chars().count() + offset; (start..start + n).collect::<Vec<_>>() };
        let at_word = cmd.match_indices(term).map(|m| m.0).find(|&i| !cmd[..i].ends_with(char::is_alphanumeric));
        let found = at_word.or(cmd.find(term)).map(|i| span(cmd, i, 0));
        if self.tool == term || self.saved.get() && cmd.split_whitespace().any(|w| w == term) { return Some((4, found.unwrap_or_default())); }
        if let Some(marks) = found { return Some((if at_word.is_some() { 3 } else { 2 }, marks)); }
        if let Some(i) = self.low_desc.find(term) { return Some((1, span(&self.low_desc, i, cmd.chars().count()))); }
        // "dkr" finds "docker": a word with the same first letter and the rest in order
        let chars: Vec<char> = cmd.chars().collect();
        for start in (0..chars.len()).filter(|&i| i == 0 || chars[i - 1].is_whitespace()) {
            let (mut marks, mut j) = (vec![], start);
            for t in term.chars() {
                match chars[j..].iter().take_while(|c| !c.is_whitespace()).position(|&c| c == t) { Some(k) => { marks.push(j + k); j += k + 1 } None => break }
            }
            if marks.len() == n && marks[0] == start { return Some((0, marks)); }
        }
        None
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

/// Parses `history` output, oldest first.
fn from_history(text: &str) -> Vec<String> {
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
    cmds
}

/// Our log, oldest first: one `time TAB command` per line, the command with `\` and newline escaped.
fn from_log(text: &str) -> Vec<String> {
    text.split('\n').filter_map(|l| l.split_once('\t').filter(|(t, _)| t.parse::<u64>().is_ok()).map(|(_, c)| unescape(c))).collect()
}

fn escape(s: &str) -> String { s.replace('\\', "\\\\").replace('\n', "\\n") }

fn unescape(s: &str) -> String {
    let (mut out, mut chars) = (String::new(), s.chars());
    while let Some(c) = chars.next() {
        out.push(if c != '\\' { c } else { match chars.next() { Some('n') => '\n', Some(c) => c, None => '\\' } });
    }
    out
}

/// Newest first, without duplicates, counting how often each was run.
fn history(cmds: &[String]) -> Vec<Entry> {
    let mut uses: HashMap<&String, u32> = HashMap::new();
    for c in cmds { *uses.entry(c).or_default() += 1; }
    let mut seen = HashSet::new();
    cmds.iter().rev().filter(|c| seen.insert(*c)).map(|c| Entry { uses: uses[c], ..Entry::new("", c, "") }).collect()
}

/// Byte ranges of the placeholder words in a built-in command, such as `FILE` or `USER@HOST`.
fn placeholders(cmd: &str) -> Vec<(usize, usize)> {
    let (b, mut out, mut i) = (cmd.as_bytes(), vec![], 0);
    while i < b.len() {
        let j = i + b[i..].iter().take_while(|c| c.is_ascii_uppercase() || c.is_ascii_digit() || **c == b'_').count();
        let option = i > 0 && b[i - 1] == b'-'; // curl -LO
        if j > i + 1 && b[i].is_ascii_uppercase() && !option && !LITERALS.contains(&&cmd[i..j]) { out.push((i, j)); }
        i = j.max(i + 1);
    }
    out
}

/// Puts each typed value in place of its placeholder (empty keeps the name), and returns the char positions of `current`.
fn fill(cmd: &str, values: &[(String, String)], current: &str) -> (String, Vec<usize>) {
    let (mut out, mut marks, mut last) = (String::new(), vec![], 0);
    for (i, j) in placeholders(cmd) {
        let name = &cmd[i..j];
        out += &cmd[last..i];
        last = j;
        let value = values.iter().find(|v| v.0 == name).map(|v| v.1.as_str()).filter(|v| !v.is_empty()).unwrap_or(name);
        let start = out.chars().count();
        if name == current { marks.extend(start..start + value.chars().count()); }
        out += value;
    }
    (out + &cmd[last..], marks)
}

/// A file in `$XDG_DATA_HOME/bashpedia` (default `~/.local/share/bashpedia`).
fn data_path(name: &str) -> PathBuf {
    let data = env::var_os("XDG_DATA_HOME").filter(|d| !d.is_empty()).map(PathBuf::from);
    data.unwrap_or_else(|| PathBuf::from(env::var_os("HOME").unwrap_or_default()).join(".local/share")).join("bashpedia").join(name)
}

/// Writes a file only the user can read, creating its folder.
fn write_private(path: &Path, bytes: &[u8]) -> io::Result<()> {
    if let Some(dir) = path.parent() { fs::create_dir_all(dir)?; }
    fs::OpenOptions::new().write(true).create(true).truncate(true).mode(0o600).open(path)?.write_all(bytes)
}

/// Writes a temp file beside `path`, then `place`s it (link or rename); the temp file never outlives an error.
fn via_temp(path: &Path, bytes: &[u8], place: fn(&Path, &Path) -> io::Result<()>) -> io::Result<()> {
    let tmp = path.with_extension(format!("{}.tmp", std::process::id()));
    let done = write_private(&tmp, bytes).and_then(|_| place(&tmp, path));
    let _ = fs::remove_file(&tmp);
    done
}

/// Creates the log from `history` output unless another shell already did: the file appears whole, and only once.
fn import(log: &Path, cmds: &[String]) -> io::Result<()> {
    let text: String = cmds.iter().map(|c| format!("0\t{}\n", escape(c))).collect();
    match via_temp(log, text.as_bytes(), |tmp, path| fs::hard_link(tmp, path)) { Err(e) if e.kind() == ErrorKind::AlreadyExists => Ok(()), done => done }
}

/// Removes every logged copy of a command, keeping other lines byte for byte. Writes a new file and renames it, so a full disk cannot lose the rest.
fn delete(log: &Path, e: &Entry) -> io::Result<usize> {
    if !e.tool.is_empty() { return Err(io::Error::other("it is built in")); }
    let (old, cmd) = (fs::read(log)?, escape(&e.cmd));
    let lines: Vec<&[u8]> = old.split(|&b| b == b'\n').collect();
    let kept: Vec<&[u8]> = lines.iter().copied().filter(|l| l.splitn(2, |&b| b == b'\t').nth(1) != Some(cmd.as_bytes())).collect();
    if kept.len() == lines.len() { return Err(io::Error::other("not in history.tsv")); }
    via_temp(log, &kept.join(&b'\n'), |tmp, path| fs::rename(tmp, path))?;
    Ok(lines.len() - kept.len())
}

/// What export writes: the commands the list shows for `query`, reversed like `history` (newest or best match last), without built-ins.
fn exported(entries: &[Entry], query: &str) -> (usize, String) {
    let cmds: Vec<_> = rank(entries, query).into_iter().rev().filter(|h| h.0.tool.is_empty()).map(|h| format!("{}\n", h.0.cmd)).collect();
    (cmds.len(), cmds.concat())
}

/// Writes to the first free `~/bashpedia-export[-N].txt`, never overwriting, and returns its name.
fn export_file(text: &str) -> io::Result<String> {
    let home = PathBuf::from(env::var_os("HOME").unwrap_or_default());
    for n in 1.. {
        let name = if n == 1 { "bashpedia-export.txt".into() } else { format!("bashpedia-export-{n}.txt") };
        match fs::OpenOptions::new().write(true).create_new(true).mode(0o600).open(home.join(&name)) {
            Err(e) if e.kind() == ErrorKind::AlreadyExists => continue,
            file => { file?.write_all(text.as_bytes())?; return Ok(name) }
        }
    }
    unreachable!()
}

/// Adds saved commands, replacing the same command in history but keeping its use count.
fn add_saved(entries: &mut Vec<Entry>, text: &str) {
    for line in text.lines() {
        let (cmd, desc) = line.split_once('\t').unwrap_or((line, ""));
        if cmd.trim().is_empty() { continue; }
        let mut new = Entry::new("", cmd, desc);
        new.saved.set(true);
        match entries.iter_mut().find(|e| e.cmd == cmd) { Some(e) => { new.uses = e.uses; *e = new } None => entries.push(new) }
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
    write_private(path, lines.iter().map(|l| format!("{l}\n")).collect::<String>().as_bytes())?; // in place: a read-only file must refuse
    e.saved.set(!e.saved.get());
    Ok(())
}

/// Entries matching every word of the query with their matched chars: best score first, then most used.
/// If none matches every word, the 10 best matching the most words; a built-in with a placeholder (it may stand
/// for the missing word) goes first, so "restart nginx" finds `sudo systemctl restart SERVICE`.
fn rank<'a>(entries: &'a [Entry], query: &str) -> Vec<(&'a Entry, Vec<usize>)> {
    let query = lower(query);
    let terms: Vec<_> = query.split_whitespace().collect();
    let mut hits: Vec<_> = entries.iter().filter(|e| !e.gone.get()).map(|e| {
        let found: Vec<_> = terms.iter().filter_map(|t| e.score(t)).collect();
        let blank = !e.tool.is_empty() && !placeholders(&e.cmd).is_empty();
        (found.len(), blank, found.iter().map(|f| f.0).sum::<u32>(), e, found.into_iter().flat_map(|f| f.1).collect())
    }).collect();
    let most = hits.iter().map(|h| h.0).max().unwrap_or(0);
    hits.retain(|h| h.0 == most && (most > 0 || terms.is_empty()));
    // Use counts only break ties, in buckets (never, 1-2, 3-6, 7-14 runs...), so a recent command still beats an old habit
    let uses = |e: &Entry| if terms.is_empty() { 0 } else { (e.uses + 1).ilog2() };
    let all = most == terms.len();
    hits.sort_by_key(|h| Reverse((!all && h.1, h.2, uses(h.3))));
    hits.truncate(if all { usize::MAX } else { 10 });
    hits.into_iter().map(|h| (h.3, h.4)).collect()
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

fn draw(prompt: &str, hits: &[(&Entry, Vec<usize>)], sel: usize, syntax: &[Entry], msg: &str) -> io::Result<()> {
    let (w, h) = size()?;
    let clip = |s: &str, n: usize| -> String { s.chars().take(n).map(|c| if c.is_control() { ' ' } else { c }).collect() };
    let (w, rows) = (w as usize, h.saturating_sub(2).max(1) as usize);
    let mut out = vec![];
    queue!(out, Clear(ClearType::All))?;
    let top = sel.saturating_sub(rows - 1);
    for (i, (e, marks)) in hits.iter().enumerate().skip(top).take(rows) {
        // Each cell: char, matched, part of the description
        let n = e.cmd.chars().count();
        let mark = if !e.tool.is_empty() { "* " } else if e.saved.get() { "+ " } else { "  " };
        let mut cells: Vec<_> = mark.chars().map(|c| (c, false, false)).collect();
        cells.extend(e.cmd.chars().enumerate().map(|(k, c)| (c, marks.contains(&k), false)));
        cells.extend(std::iter::repeat_n((' ', false, false), 46usize.saturating_sub(n) + 1));
        if !e.desc.is_empty() {
            cells.extend("# ".chars().map(|c| (c, false, true)));
            cells.extend(e.desc.chars().enumerate().map(|(k, c)| (c, marks.contains(&(n + k)), true)));
        }
        queue!(out, MoveTo(0, (i - top + 1) as u16))?;
        if i == sel { queue!(out, SetAttribute(Attribute::Reverse))?; }
        for (c, matched, desc) in cells.into_iter().take(w) {
            let underline = if matched { Attribute::Underlined } else { Attribute::NoUnderline };
            let color = if desc { Color::DarkCyan } else { Color::Reset };
            queue!(out, SetForegroundColor(color), SetAttribute(underline), Print(if c.is_control() { ' ' } else { c }))?;
        }
        queue!(out, ResetColor, SetAttribute(Attribute::Reset))?;
    }
    let word = |t: &str| syntax.iter().find(|s| s.tool == t);
    let help = hits.get(sel).and_then(|(e, _)| word(&e.tool).or_else(|| e.cmd.split_whitespace().find_map(word)));
    let hint = help.map_or("Enter insert, ^S save, ^D delete, ^O export, Esc cancel".into(), |s| format!("Syntax: {}", s.cmd));
    if h > 2 {
        let note = clip(if msg.is_empty() { &hint } else { msg }, w);
        queue!(out, MoveTo(0, h - 1), SetForegroundColor(Color::Yellow), Print(note), ResetColor)?;
    }
    queue!(out, MoveTo(0, 0), Print(clip(prompt, w)))?;
    io::stderr().write_all(&out)
}

/// Applies a text-editing key or paste; false if the event was something else.
fn edit(text: &mut String, event: &Event) -> bool {
    match event {
        Event::Paste(s) => *text += s,
        Event::Key(k) => match (k.code, k.modifiers - KeyModifiers::SHIFT) {
            (Char('u'), KeyModifiers::CONTROL) => text.clear(),
            (Backspace, _) => { text.pop(); }
            (Char(c), KeyModifiers::NONE) => text.push(c),
            _ => return false,
        },
        _ => return false,
    }
    true
}

/// Asks for each placeholder of a built-in in turn. `None`: back to the list; `Some(None)`: cancel.
fn ask(e: &Entry, syntax: &[Entry]) -> io::Result<Option<Option<String>>> {
    let mut values: Vec<(String, String)> = vec![];
    for (i, j) in placeholders(&e.cmd) {
        if !values.iter().any(|v| v.0 == e.cmd[i..j]) { values.push((e.cmd[i..j].into(), String::new())); }
    }
    let mut k = 0;
    while k < values.len() {
        let (text, marks) = fill(&e.cmd, &values, &values[k].0);
        let note = format!("Fill {} ({}/{}): Enter next, empty keeps it, Esc back", values[k].0, k + 1, values.len());
        draw(&format!("{}> {}", values[k].0, values[k].1), &[(&Entry::new(&e.tool, &text, ""), marks)], 0, syntax, &note)?;
        let event = event::read()?;
        if edit(&mut values[k].1, &event) { continue; }
        if let Event::Key(key) = event {
            match (key.code, key.modifiers - KeyModifiers::SHIFT) {
                (Esc, _) if k == 0 => return Ok(None),
                (Esc, _) => k -= 1,
                (Char('c' | 'g'), KeyModifiers::CONTROL) => return Ok(Some(None)),
                (Enter | Tab, _) => k += 1,
                _ => {}
            }
        }
    }
    Ok(Some(Some(fill(&e.cmd, &values, "").0)))
}

fn run(entries: &[Entry], syntax: &[Entry], saved: &Path, log: &Path, mut query: String) -> io::Result<Option<String>> {
    enable_raw_mode()?;
    let _screen = Screen;
    execute!(io::stderr(), EnterAlternateScreen, DisableLineWrap)?;
    // Run directly: a pasted newline must not exit and run the rest. Under Ctrl+R, bash already did this.
    if io::stdin().is_terminal() { execute!(io::stderr(), EnableBracketedPaste)?; }
    let (mut hits, mut sel, mut msg) = (rank(entries, &query), 0, String::new());
    loop {
        draw(&format!("> {query}"), &hits, sel, syntax, &msg)?;
        let (old, event, armed) = (query.clone(), event::read()?, msg == ARM);
        msg.clear();
        if !edit(&mut query, &event) && let Event::Key(k) = event {
            match (k.code, k.modifiers - KeyModifiers::SHIFT) {
                (Esc, _) | (Char('c' | 'g'), KeyModifiers::CONTROL) => return Ok(None),
                (Enter | Tab, _) => if let Some((e, _)) = hits.get(sel) {
                    if e.tool.is_empty() || placeholders(&e.cmd).is_empty() { return Ok(Some(e.cmd.clone())); }
                    if let Some(done) = ask(e, syntax)? { return Ok(done); }
                },
                (Up, _) | (Char('p'), KeyModifiers::CONTROL) => sel = sel.saturating_sub(1),
                (Down, _) | (Char('n' | 'r'), KeyModifiers::CONTROL) => sel = (sel + 1).min(hits.len().saturating_sub(1)),
                (Char('s'), KeyModifiers::CONTROL) => if let Some((e, _)) = hits.get(sel) {
                    msg = match toggle(saved, e) {
                        Ok(()) => if e.saved.get() { "Saved" } else { "Removed" }.into(),
                        Err(err) => format!("Cannot save: {err}"),
                    }
                },
                // Two presses, so a habitual Ctrl+D (exit) deletes nothing
                (Char('d'), KeyModifiers::CONTROL) => if let Some((e, _)) = hits.get(sel) {
                    msg = if !armed { ARM.into() } else { match delete(log, e) {
                        Ok(n) => { e.gone.set(!e.saved.get()); format!("Deleted {n}") }
                        Err(err) => format!("Cannot delete: {err}"),
                    } }
                },
                (Char('o'), KeyModifiers::CONTROL) => {
                    let (n, text) = exported(entries, &query);
                    msg = match export_file(&text) { Ok(name) => format!("Exported {n} to ~/{name}"), Err(err) => format!("Cannot export: {err}") };
                }
                _ => {}
            }
        }
        if query != old { sel = 0; }
        if query != old || msg.starts_with("Deleted") { hits = rank(entries, &query); sel = sel.min(hits.len().saturating_sub(1)); }
    }
}

/// `bashpedia [--] QUERY` opens the list; `--import` creates the log from `history` on stdin; `--export [QUERY]` prints commands.
fn main() -> ExitCode {
    let args: Vec<String> = env::args_os().skip(1).map(|a| a.to_string_lossy().into_owned()).collect();
    let mode = args.first().map_or("", String::as_str);
    let query = if matches!(mode, "--" | "--export") { args.get(1) } else { args.first() }.cloned().unwrap_or_default();
    let (log, path) = (data_path("history.tsv"), data_path("bookmarks.tsv"));
    let mut input = vec![];
    if mode != "--export" && !io::stdin().is_terminal() { let _ = io::stdin().read_to_end(&mut input); }
    let mut cmds = from_history(&String::from_utf8_lossy(&input));
    if mode == "--import" {
        return import(&log, &cmds).map_or_else(|e| { eprintln!("bashpedia: {e}"); ExitCode::FAILURE }, |_| ExitCode::SUCCESS);
    }
    // Bash pipes its history only while our log is not being written
    if cmds.is_empty() { cmds = from_log(&String::from_utf8_lossy(&fs::read(&log).unwrap_or_default())); }
    let mut entries = history(&cmds);
    add_saved(&mut entries, &String::from_utf8_lossy(&fs::read(&path).unwrap_or_default()));
    if mode == "--export" { let _ = io::stdout().write_all(exported(&entries, &query).1.as_bytes()); return ExitCode::SUCCESS; }
    let (syntax, mut commands) = bookmarks();
    for c in &mut commands { c.uses = entries.iter().find(|e| e.cmd == c.cmd).map_or(0, |e| e.uses); }
    entries.extend(commands);
    match run(&entries, &syntax, &path, &log, query) {
        Ok(Some(cmd)) => { println!("{cmd}"); ExitCode::SUCCESS }
        Ok(None) => ExitCode::FAILURE,
        Err(e) => { eprintln!("bashpedia: {e}"); ExitCode::FAILURE }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;
    fn mode(p: &Path) -> u32 { fs::metadata(p).unwrap().permissions().mode() & 0o777 }
    fn parsed(text: &str) -> Vec<Entry> { history(&from_history(text)) }
    fn cmds(hits: Vec<(&Entry, Vec<usize>)>) -> Vec<&str> { hits.into_iter().map(|h| h.0.cmd.as_str()).collect() }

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
        assert!(rank(&cmds, "GREP")[..10].iter().all(|e| e.0.tool == "grep"));
        assert_eq!(rank(&cmds, "docker ps")[0].0.cmd, "docker ps -a");
        assert_eq!(rank(&cmds, "dkr")[0].0.tool, "docker");
        assert_eq!(rank(&cmds, "zombie")[0].0.tool, "ps");
        assert!(rank(&cmds, "qqqq").is_empty());
        // nothing matches every word: the rows matching the most words, a placeholder standing for one
        assert_eq!(rank(&cmds, "restart nginx")[0].0.cmd, "sudo systemctl restart SERVICE");
        assert_eq!(rank(&cmds, "who is on port 80")[0].0.cmd, "sudo ss -tlnp 'sport = :PORT'");
        assert!(rank(&cmds, "kill process")[..3].iter().all(|e| e.0.tool == "kill"));
        assert_eq!(rank(&cmds, "symlink").len(), 1);
        assert!(rank(&cmds, "xyzzy file").len() <= 10);
    }

    #[test]
    fn highlights_matched_chars() {
        assert_eq!(Entry::new("docker", "docker ps -a", "").score("dkr"), Some((0, vec![0, 3, 5])));
        let (_, cmds) = bookmarks();
        let (e, marks) = &rank(&cmds, "zombie")[0];
        assert!(!marks.is_empty() && marks.iter().all(|&m| m >= e.cmd.chars().count()));
        assert_eq!(rank(&parsed("    1  echo Ärger\n"), "ä")[0].1, [5]);
    }

    #[test]
    fn use_counts_break_ties_only() {
        let h = parsed("    1  a x\n    2  a x\n    3  a x\n    4  a y\n");
        assert_eq!(h.iter().map(|e| (e.cmd.as_str(), e.uses)).collect::<Vec<_>>(), [("a y", 1), ("a x", 3)]);
        assert_eq!(cmds(rank(&h, "a")), ["a x", "a y"]);
        assert_eq!(cmds(rank(&h, "")), ["a y", "a x"]);
        let text: String = (1..=6).map(|i| format!("{i:>5}  echo {}\n", if i < 6 { "xbeta" } else { "beta" })).collect();
        assert_eq!(cmds(rank(&parsed(&text), "beta"))[0], "echo beta");
    }

    #[test]
    fn placeholders_are_found_and_filled() {
        let (_, cmds) = bookmarks();
        let mut names: Vec<_> = cmds.iter().flat_map(|e| placeholders(&e.cmd).into_iter().map(|(i, j)| e.cmd[i..j].to_string())).collect();
        names.sort();
        names.dedup();
        assert_eq!(names, ["ARCHIVE", "BRANCH", "COMMAND", "COMMAND1", "COMMAND2", "CONTAINER", "CONTAINER_PORT", "DEST", "DEVICE", "DIR", "DOMAIN", "END_PATTERN",
            "EXT", "FILE", "FILE1", "FILE2", "FILE3", "GATEWAY", "GROUP", "HOST", "HOST_PORT", "IFACE", "IMAGE", "IP", "JUMP_HOST", "KEY", "KEYWORD",
            "KEY_FILE", "LINK", "LOCAL_PORT", "MAC", "MESSAGE", "NAME", "NEW", "NEW_PATH", "NUMBER", "OLD", "OLD_PATH", "PACKAGE", "PATTERN",
            "PATTERN1", "PATTERN2", "PID", "PID1", "PID2", "PORT", "PREFIX", "REMOTE_PORT", "SERVICE", "SRC", "START_PATTERN", "TARGET", "TEXT",
            "TOKEN", "TYPE", "URL", "USER", "VALUE", "WORD"]);
        let names = |cmd: &str| placeholders(cmd).into_iter().map(|(i, j)| cmd[i..j].to_string()).collect::<Vec<_>>();
        assert_eq!(names("awk 'NR>=10 && NR<=20' FILE"), ["FILE"]);
        assert!(names("top -o %MEM").is_empty() && names("git reset --soft HEAD~1").is_empty() && names("curl -LO URL") == ["URL"]);
        let values = [("USER", "bob"), ("JUMP_HOST", "gw"), ("HOST", "")].map(|(n, v)| (n.to_string(), v.to_string()));
        assert_eq!(fill("ssh -J USER@JUMP_HOST USER@HOST", &values, "USER"), ("ssh -J bob@gw bob@HOST".into(), vec![7, 8, 9, 14, 15, 16]));
    }

    #[test]
    fn history_is_newest_first_unique_and_multiline() {
        let h = parsed("    8  ls\n    9* echo 'a\n 10 b'\n   10  ls\n");
        assert_eq!(h.iter().map(|e| e.cmd.as_str()).collect::<Vec<_>>(), ["ls", "echo 'a\n 10 b'"]);
    }

    #[test]
    fn saving_and_removing_keeps_other_lines() {
        let dir = env::temp_dir().join(format!("bashpedia-test-{}", std::process::id()));
        let (path, cmd) = (dir.join("new/bookmarks.tsv"), Entry::new("", "make", ""));
        toggle(&path, &cmd).unwrap();
        assert_eq!(mode(&path), 0o600);
        fs::write(&path, "a b\tkeep\nmake\t").unwrap(); // hand-edited: no final newline
        let mut entries = parsed("    1  make\n    2  ls\n");
        add_saved(&mut entries, &fs::read_to_string(&path).unwrap());
        assert_eq!(entries.iter().map(|e| (e.cmd.as_str(), e.saved.get())).collect::<Vec<_>>(), [("ls", false), ("make", true), ("a b", true)]);
        toggle(&path, &cmd).unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "a b\tkeep\n");
        assert!(toggle(&path, &Entry::new("", "a\nb", "")).is_err() && toggle(&path, &Entry::new("ls", "ls", "")).is_err());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn log_escapes_counts_and_exports() {
        for s in ["a\tb", "x\\ny", "one\ntwo", "a & b", "a\rb", "end\\"] { assert_eq!(unescape(&escape(s)), s); }
        let e = history(&from_log("0\tls\n5\tls\njunk\nx\ty\n7\techo a\\nb\\\\n\n"));
        assert_eq!(e.iter().map(|e| (e.cmd.as_str(), e.uses)).collect::<Vec<_>>(), [("echo a\nb\\n", 1), ("ls", 2)]);
        let mut e = history(&["a", "b"].map(String::from));
        e.push(Entry::new("ls", "ls -l", "List"));
        assert_eq!(exported(&e, ""), (2, "a\nb\n".to_string()));
    }

    #[test]
    fn import_once_and_delete_by_bytes() {
        let dir = env::temp_dir().join(format!("bashpedia-log-{}", std::process::id()));
        let log = dir.join("bashpedia/history.tsv");
        import(&log, &from_history("    1  a\n    2  b\\c\n")).unwrap();
        import(&log, &from_history("    1  other\n")).unwrap(); // another shell got there first
        assert_eq!((fs::read_to_string(&log).unwrap(), mode(&log)), ("0\ta\n0\tb\\\\c\n".to_string(), 0o600));
        fs::write(&log, b"0\tls\n0\tcaf\xe9\n5\tls\n6\tb\\\\c\n").unwrap();
        assert_eq!(delete(&log, &Entry::new("", "ls", "")).unwrap(), 2);
        assert_eq!(delete(&log, &Entry::new("", "b\\c", "")).unwrap(), 1);
        assert_eq!((fs::read(&log).unwrap(), mode(&log)), (b"0\tcaf\xe9\n".to_vec(), 0o600));
        assert!(delete(&log, &Entry::new("", "ls", "")).is_err() && delete(&log, &Entry::new("ls", "ls -l", "")).is_err());
        assert_eq!(fs::read_dir(log.parent().unwrap()).unwrap().count(), 1); // no temp file left
        fs::remove_dir_all(dir).unwrap();
    }
}
