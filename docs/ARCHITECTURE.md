# Bashpedia: architecture (stage 3)

## Diagram

```mermaid
flowchart TD
    K["Ctrl+R in bash"] --> B["bind -x calls __bashpedia in bashpedia.bash"]
    B -->|"history on stdin, READLINE_LINE as arg 1"| L["load history with use counts + bookmarks.tsv + embedded commands.tsv"]
    L --> U["list UI: keys from /dev/tty, drawn on stderr, matches underlined"]
    U -->|"type"| M["filter, rank by score then uses"] --> U
    U -->|"Ctrl+S"| P["save or remove in bookmarks.tsv"] --> U
    U -->|"Enter / Tab on a built-in with placeholders"| F["fill UI: one prompt per distinct placeholder"]
    F -->|"Esc on the first placeholder"| U
    F -->|"Enter / Tab on the last placeholder"| S
    U -->|"Enter / Tab otherwise"| S["restore terminal, print command on stdout, exit 0"]
    U & F -->|"Esc in list / Ctrl+C / Ctrl+G"| X["restore terminal, print nothing, exit 1"]
    S --> I["bash sets READLINE_LINE, cursor at end; nothing runs"]
    X --> N["prompt line left unchanged"]
```

## Files

| File | Job | Max lines |
|---|---|---|
| `src/main.rs` | Load, rank, highlight, fill, UI, save, unit tests (~110 lines of tests) | 380 |
| `data/commands.tsv` | 24 tools: 24 syntax rows + 240 commands | 264 |
| `bashpedia.bash`, `install.sh` | Define `bashpedia` + bind Ctrl+R (emacs, vi-insert, vi-command); install for the current user | 12 each |
| `Dockerfile` | `build` (cargo test + static musl binary), `dist` (3 files), Debian runtime that runs `install.sh` | 20 |
| `Cargo.toml`, `Cargo.lock` | One dependency: `crossterm` 0.29 | 10 (toml) |
| `.github/workflows/build.yml` | Job `build`: image, smoke, dist artifact, bookmarks, distros, **search**; job `commands` | 30 |
| `tests/ui.sh` | tmux helpers `open keys fail sees check`, plus new `styled` (grep -E on `capture-pane -ept`) | 10 |
| `tests/search.sh` (new) | Stage 3 in the image: highlight, ranking by use, placeholder filling | 40 |
| `tests/smoke.sh`, `bookmarks.sh`, `distros.sh`, `commands.sh`, `server.py` | Basics; odd bookmark files; 4 releases; data commands run for real (CI only) | as now |

All files use LF; `target/` and `dist/` are git-ignored. No Docker on the host: every check runs on GitHub Actions.

## Data format

`data/commands.tsv`: tab-separated, no header. Per tool: one 2-column syntax row, then ten rows of `tool`, `command`, `description`, most useful first.

```
grep	grep [OPTION]... PATTERN [FILE]...
grep	grep -rn 'PATTERN' DIR	Search a directory recursively, with line numbers
```

Placeholders are UPPERCASE words, never `<file>` (bash reads that as a redirect). Prefix `sudo` where needed. Write for Debian.
**Placeholder rule** (command column of built-ins only): a maximal run of `A-Z 0-9 _` that starts with `A-Z`, is at least 2 chars, does not follow `-` (`curl -LO`), and is not in `const LITERALS = [NR, NF, END, HEAD, MEM, CPU, PERCENT_MEM, PERCENT_CPU]`. So `USER@HOST` gives `USER`,`HOST`; `HOST_PORT:CONTAINER_PORT`, `'*.EXT'`, `PID1,PID2`, `IP/24`, `ARCHIVE.tar.gz` work; `-C`, `Content-Type`, `$1`, `HEAD~1`, `%MEM`, `100M`, `http_code`, `'%s'`, `sudo` are literal. Syntax rows (`ARG`, `OPTION`) are never inserted, so never filled.

`$XDG_DATA_HOME/bashpedia/bookmarks.tsv` (unset or empty: `~/.local/share`): `command`, optional tab + `description`, e.g. `make test<TAB>Run the project's tests`. Every nonblank line is a command.

## Behavior

**Install**: the `dist` target writes `bashpedia`, `bashpedia.bash`, `install.sh` (CI uploads them as artifact `bashpedia-linux`). `sh install.sh` (no sudo) `cd`s to its folder, `install -m 755/644` into `~/.local/lib/bashpedia/`, appends `source ~/.local/lib/bashpedia/bashpedia.bash` to `~/.bashrc` unless present (`grep -qxF`, leading newline). `bashpedia.bash` returns 0 if `$-` lacks `i`; `bashpedia()` runs the binary beside the file; `__bashpedia` pipes `HISTTIMEFORMAT= history` in, sets `READLINE_LINE` and `READLINE_POINT=999999999`, returns 0 on cancel.

**History**: newest first; a line starting with the next expected number is a new entry, else it continues the previous one; invalid UTF-8 replaced; skipped if stdin is a terminal. **New**: count each command before de-duplicating into `Entry.uses: u32`.

**Entries**: history, then saved (replacing the same `cmd` in history and **keeping its `uses`**), then built-ins. A built-in's `uses` = `uses` of the entry with identical `cmd` (exact text only).

**Ranking**: split the query on whitespace; lowercase **per char** (first char of `char::to_lowercase`) so lowered text has the same char count as the original. Every term must match; scores are summed. Sort key, descending, stable: `(score, (uses + 1).ilog2())`; the second part is 0 for an empty query, which stays pure newest first. Buckets: never run 0, 1-2 runs 1, 3-6 runs 2, 7-14 runs 3. A higher score always wins, so frequency only reorders equal scores, and recency decides within a bucket.

| Term | Score | Highlighted chars |
|---|---|---|
| equals the built-in's tool, or a whole word of a saved command | 4 | first word-start occurrence in the command, else first occurrence, else none |
| substring at a word start / elsewhere in the command | 3 / 2 | that same occurrence |
| substring of the description | 1 | first occurrence in the description |
| letters in order within one word, same first letter (`dkr`) | 0 | the greedily matched letters of the first such word |

`score` returns the score and the char indices (description indices offset by the command's char count); `rank` keeps the union per entry.

**Screen**: row 1 `> query`; rows `* ` built-in, `+ ` saved, `  ` history, command padded to 46, then `# description` in dark cyan; selected row reversed. Rows are built char by char and clipped to the width by chars; matched chars get `Underlined` then `NoUnderline` (never a full reset), so they read on both reversed and normal rows. Last row (height > 2), yellow: after Ctrl+S `Saved`, `Removed` or `Cannot save: REASON`; else `Syntax: ...` of the selected command's first known tool; else `Enter insert, Ctrl+S save/remove, Esc cancel`. Control characters display as spaces but insert unchanged.

**Fill** (built-ins only; history and saved insert as-is): Enter/Tab on a built-in with placeholders opens fill for its distinct placeholder names, in order of first appearance. The same `draw` is reused: row 1 `NAME> value`; one row = the command with earlier values substituted, reversed, every occurrence of the current name underlined; last row `Fill NAME (i/n): Enter next, empty keeps it, Esc back`.
- Typing, paste, Backspace and Ctrl+U edit the value. Enter/Tab accepts it; empty keeps `NAME` as text. After the last, print the result and exit 0.
- Esc: back to the previous placeholder with its value restored for editing; on the first, back to the list with query and selection unchanged. Ctrl+C/G cancel everything (exit 1). Up/Down/Ctrl+S do nothing.
- Substitution walks the placeholder runs, never `str::replace` (`HOST` must not hit `JUMP_HOST`). Values are inserted verbatim and never executed: `my file` for `FILE` becomes two words; quoting is the user's job.

**Ctrl+S**: saves the selected history command or removes a saved one; refuses built-ins and commands with control characters; rereads the file, drops lines with that command, appends if saving, creates the folder, writes in place (new file 0600); `saved` flips only on success; invalid UTF-8 refuses to write. The list does not reorder until the query changes. **Other keys**: text and paste edit; Backspace; Ctrl+U clears; Up/Down, Ctrl+P/N move; Ctrl+R down; Enter/Tab select; Esc, Ctrl+C/G cancel.

## Decisions

- **Score first, then use bucket**: a frequent command never buries a better match; rejected adding uses into the score (unpredictable).
- **`ilog2` buckets, not raw counts**: one fresh command is not buried by one run twice long ago; rejected decay or timestamps (`HISTTIMEFORMAT=` is empty).
- **Empty query stays newest first**: Ctrl+R muscle memory and the existing tests; rejected most-used first.
- **Built-ins gain from exact text only**: free lookup; rejected matching filled templates (a wildcard matcher, and the filled command already ranks as history).
- **Underline for matches**: readable on reversed and normal rows in any palette; rejected colors (vanish when reversed).
- **Fill inside the UI**: shows every placeholder, fills repeats once; rejected placing the cursor (bash cannot select a word, only one placeholder).
- **Fill built-ins only**: history has `export PATH=...`, `echo $HOME`; rejected filling every entry.
- **Deny list of 8 words + a unit test pinning all placeholder names**: new data cannot silently add a literal; rejected `$`/`%` context rules (more code, still misses `NR`, `END`).
- **Kept**: static musl from `rust:alpine`; separate `install.sh`; program in `lib`, bookmarks in `share`; Ctrl+S; reread then write in place; `crossterm` only; Drop guard restores the terminal; Debian runtime.
- **Not in stage 3**: other shells, config files, AI, ARM builds, description prompt.

## Acceptance checks

File in brackets; all run on GitHub Actions. `unit` = `cargo test` in the Dockerfile `build` stage.
1. [unit] Stage 2 tests still pass (24 tools x 10 unique commands; `GREP`, `docker ps`, `dkr`, `zombie`, `qqqq` ranking; history parsing; save/remove with mode 0600 and refusals).
2. [unit] Highlight: `dkr` on `docker ps -a` gives `[0, 3, 5]`; `zombie` gives only description indices; history `echo Ärger` with query `ä` gives `[5]` (char, not byte, index).
3. [unit] Uses: history oldest-to-newest `a x`,`a x`,`a x`,`a y` gives `a x` 3 uses; query `a` ranks `a x` first, empty query `a y` first; `echo xbeta` x5 plus `echo beta` x1, query `beta`: `echo beta` first.
4. [unit] Placeholders: sorted distinct names over all built-ins equal a fixed list in the test; `awk 'NR>=10 && NR<=20' FILE` -> `[FILE]`; `top -o %MEM` and `git reset --soft HEAD~1` -> `[]`; filling `ssh -J USER@JUMP_HOST USER@HOST` with `bob`, `gw`, empty gives `ssh -J bob@gw bob@HOST`.
5. [search.sh] Run `echo xbeta` 3 times, then `echo beta`, `clear`; Ctrl+R `beta`: row 2 is `  echo beta`. Ctrl+U, `xbe`: row 2 `  echo xbeta`. Run `df -hl` twice; query `df`: row 2 is `* df -hl`.
6. [search.sh] Empty query: row 2 is the latest command and `styled` finds no underline. Query `dkr`: row 2 matches `\e\[([0-9]*;)*4[;m]` and a reverse SGR.
7. [search.sh] History `echo` + 60 x `Ä`; window 20x6; query `ä`: row 2 is exactly 20 chars, `  echo ÄÄÄ...`; nothing wraps to row 3.
8. [search.sh] Ctrl+R `ssh -J`, Enter: sees `USER> ` and `Fill USER (1/3)`. Type `bob`, Enter, type `gw`, Esc: sees `USER> bob`. Enter, Enter (keeps `gw`), Enter (empty): line shows `ssh -J bob@gw bob@HOST`; nothing ran.
9. [search.sh] `chmod +x`, Enter, `my file`, Enter: line is `chmod +x my file`. `END {print NR}`, Enter: sees `Fill FILE (1/1)`. `HEAD~1`, `%MEM` and history `echo HELLO WORLD` insert at once. Esc on the first placeholder shows the list, query kept; Ctrl+C in fill leaves the line unchanged; `stty -a` identical before and after a fill.
10. [smoke.sh, bookmarks.sh] Stage 2 checks still pass: insert without running, Ctrl+S save/remove, odd files, two UIs, read-only file, 5x1 window, saved `make` rows above history.
11. [distros.sh] Installs on ubuntu 18.04/24.04, debian 10/13 as non-root, also after `set -o vi`. Update: `grep -rn` now needs Enter 3 times (fill, keep `PATTERN`, keep `DIR`) before `grep -rn 'PATTERN' DIR` appears.
12. [commands.sh, job `commands`] Every find, ss, systemctl, journalctl, tar, ssh, curl, df, du, chmod, git and docker command runs as described.
