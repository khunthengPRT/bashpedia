# Bashpedia: architecture (stage 2)

## Diagram

```mermaid
flowchart TD
    K["Ctrl+R in bash"] --> B["bind -x calls the function in bashpedia.bash"]
    B -->|"history on stdin, READLINE_LINE as arg 1"| L["load history + personal bookmarks.tsv + embedded commands.tsv"]
    L --> U["UI: keys from /dev/tty, drawn on stderr"]
    U -->|"type"| M["filter + rank"] --> U
    U -->|"Ctrl+S"| P["save or remove in bookmarks.tsv"] --> U
    U -->|"Enter / Tab"| S["restore terminal, print command on stdout, exit 0"]
    U -->|"Esc / Ctrl+C / Ctrl+G"| X["restore terminal, print nothing, exit 1"]
    S --> I["bash sets READLINE_LINE and READLINE_POINT; nothing runs"]
    X --> N["prompt line left unchanged"]
```

## Files

| File | Job | Max lines |
|---|---|---|
| `src/main.rs` | Load, rank, UI, save, tests | 220 |
| `data/commands.tsv` | 24 tools, 240 commands | 264 (11 per tool) |
| `bashpedia.bash` | Define `bashpedia`, bind Ctrl+R in emacs, vi-insert and vi-command | 12 |
| `install.sh` | Install for the current user | 10 |
| `Dockerfile` | Stages: `build` (test + static binary), `dist` (files to copy), Debian runtime | 24 |
| `Cargo.toml`, `Cargo.lock` | One dependency: `crossterm` | 10 (toml) |

All files use LF. Add `dist/` to `.gitignore`.

## Data format

`data/commands.tsv`: tab-separated, no header. Per tool: one 2-column syntax row, then ten rows of `tool`, `command`, `description`, most useful first.

```
grep	grep [OPTION]... PATTERN [FILE]...
grep	grep -rn 'PATTERN' DIR	Search a directory recursively, with line numbers
```

Placeholders are UPPERCASE words, never `<file>` (bash reads that as a redirect). Prefix `sudo` where needed. Write for Debian.

`$XDG_DATA_HOME/bashpedia/bookmarks.tsv` (unset or empty: `~/.local/share`): `command`, optional tab + `description` (added by hand-editing). Every nonblank line is a command, so no line is malformed.

```
make test	Run the project's tests
```

## Behavior

**Install**: `docker build --target dist --output dist .` writes `bashpedia`, `bashpedia.bash`, `install.sh` to `dist/`. Copy that folder to Linux and run `sh install.sh` (no sudo). It `cd`s to its own folder, uses `install -m` (restores the exec bit Windows drops; safe while in use) to copy the first two into `~/.local/lib/bashpedia/`, and appends `source ~/.local/lib/bashpedia/bashpedia.bash` to `~/.bashrc` unless that exact line is there (`grep -qxF`; start with a newline, as the file may lack a final one). Rerun to upgrade. Uninstall: delete that folder and line; bookmarks stay.

**`bashpedia.bash`**: return 0 at once if `$-` has no `i`. `bashpedia() { "${BASH_SOURCE[0]%/*}/bashpedia" "$@"; }` finds the binary beside it, so PATH is never needed; Ctrl+R calls this function, and typing `bashpedia` opens the dictionary.

**History**: `HISTTIMEFORMAT= history` on stdin, newest first, duplicates removed, invalid UTF-8 replaced. A line starting with the next expected number is a new entry; any other continues the previous one. Skipped if stdin is a terminal.

**Entry order**: history, personal, built-in. A personal command also in history is shown once, at its history position. Implementation: `Entry` gains `saved: Cell<bool>`, `tool` stays empty; on load replace the entry with the same `cmd`, else push. `bookmarks()` and its 10-per-tool test are unchanged.

**Ranking**: split the query on whitespace, ignore case; every term must match. Scores are summed; stable sort.

| Term | Score |
|---|---|
| equals the built-in's tool, or any whole word of a saved command | 4 |
| substring at a word start / elsewhere in the command | 3 / 2 |
| substring of the description | 1 |
| letters in order within one word of the command, same first letter (`dkr`) | 0 |

**Ctrl+S**: saves the selected history command, or removes a saved one. The list does not reorder until the query changes, so a second press undoes it, keeping the description.
- Steps: read the file now (missing = empty; other read errors, including invalid UTF-8, abort), drop lines whose command matches, append the row if saving, create the folder, write in place (new file mode 0600). Flip `saved` only on success.
- Refuse built-ins, and commands with any control character (multi-line, tab). Loading never fails: an unreadable file counts as empty, invalid UTF-8 is replaced.

**Screen**: row 1 `> query`; rows marked `*` built-in, `+` saved, blank history, then `# description`; selection highlighted. Last row (windows over 2 rows): after Ctrl+S, `Saved`, `Removed` or `Cannot save: REASON` until the next key; else `Syntax: ...` of the selected command's first known tool; else the hint `Enter insert, Ctrl+S save/remove, Esc cancel`. Control characters display as spaces but insert unchanged.

**Other keys**: text and paste edit; Backspace; Ctrl+U clears; Up/Down, Ctrl+P/N move; Ctrl+R down; Enter/Tab select; Esc, Ctrl+C/G cancel.

## Decisions

- **Static musl via `rust:alpine` build stage**: runs on any Linux of that CPU, no target flags (ARM: `--platform linux/arm64`); rejected building on an old glibc.
- **Separate `install.sh`**: about 8 plain lines; rejected making the sourced file install itself. The runtime image runs it too (`COPY --from=dist`), so every build tests it.
- **Program in `lib`, bookmarks in `share`**: uninstalling cannot delete bookmarks; rejected one folder.
- **Ctrl+S**: means "save" and is free in raw mode; rejected Ctrl+B (tmux prefix) and Ctrl+D (a late press closes the shell).
- **Refuse multi-line commands**: rare, as bash joins most onto one line; rejected escaping, which breaks hand-edited backslashes.
- **Reread, then write in place**: keeps other shells' saves, symlinks and read-only files; rejected temp + rename (replaces both), locking (writes are milliseconds apart at most).
- **Kept from stage 1**: `crossterm` only; hand-written matcher; history on stdin, not HISTFILE; query taken verbatim as arg 1; Drop guard restores the terminal (never `panic = "abort"`); `READLINE_POINT=999999999`; Debian runtime, as busybox tools differ.
- **Runtime packages**: stage 1's plus `systemd openssh-client curl git ca-certificates xz-utils`.
- **Not in stage 2**: highlighting, frequency, placeholder filling, other shells, config, description prompt.

## Acceptance checks

1. `docker build -t bashpedia .` passes its tests (data shape, ranking, history, and save/remove on a temp file incl. mode 0600); data has 24 tools. In the image under tmux, Ctrl+R then `grep` lists 10 `*` grep commands first, with its syntax last.
2. Enter inserts without running, cursor at the end; Esc, Ctrl+C, Ctrl+G leave the typed line unchanged; `stty -a` is identical before and after, also after Ctrl+S. With an empty query the latest command is first, once, even if saved.
3. `docker ps`, `dkr` and a description word find the right entry; a no-match query plus Enter or Ctrl+S does nothing. Tiny (10x3, 5x1) and resized windows, emoji, quotes, `$(...)`, leading `-`, multi-line and 10,000-line history all work.
4. The `dist` command writes exactly 3 files; copied without exec bits into `ubuntu:18.04`, `ubuntu:24.04`, `debian:10` and `debian:13`, Ctrl+R works as a non-root user, also after `set -o vi`.
5. `install.sh` run twice, from another directory, adds one `source` line; works with no `~/.bashrc` or one lacking a final newline; works with no `~/.local/bin` on PATH; `bash -c 'source ~/.bashrc'` prints nothing.
6. Ctrl+S on a history command shows `+` and `Saved`; a new shell with empty history finds it. Ctrl+S again shows `Removed`, and the next search lacks it. New file mode is 600.
7. Ctrl+S on a built-in or multi-line command shows `Cannot save` and leaves the file unchanged. As non-root, a read-only file does too, and is not replaced.
8. Hand-edited files (no final newline, CRLF, blank lines, duplicates, invalid UTF-8, descriptions) load; saving or removing keeps every other valid line; invalid UTF-8 refuses to write.
9. Two open UIs each save a different command: both survive. Query `make` ranks a saved `sudo make install` above an unsaved `make` in history.
10. Every data command does what it says (`docker`, `systemctl`, `journalctl` need daemons: expect UNTESTED).
