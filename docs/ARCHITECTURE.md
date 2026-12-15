# Bashpedia: architecture (stage 3, dictionary of 25 tools)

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
| `src/main.rs` | Load, rank, highlight, fill, UI, save, unit tests; **only test edits** for the bigger dictionary | 380 |
| `data/commands.tsv` | **25 tools: 25 syntax rows + 410 commands** (30 each for git, ip, ufw, grep, htop, ps, apt, iperf3; 10 for the other 17) | 435 |
| `bashpedia.bash`, `install.sh` | Define `bashpedia` + bind Ctrl+R (emacs, vi-insert, vi-command); install for the current user | 12 each |
| `Dockerfile`, `Cargo.toml` | `build` (cargo test + static musl), `dist` (3 files), Debian runtime; one dependency `crossterm` 0.29 | 20 / 10 |
| `.github/workflows/build.yml` | Job `build`: image, smoke, dist artifact, bookmarks, distros, search; job `commands` (unchanged) | 30 |
| `tests/commands.sh` | Data commands run for real (CI only); **+20 git and +30 grep tests**, `grep` joins the coverage loop | +55 |
| `tests/ui.sh`, `search.sh`, `smoke.sh`, `bookmarks.sh`, `distros.sh`, `server.py` | tmux helpers; stage 3 search; basics; odd bookmark files; 4 releases | as now |
| `CLAUDE.md`, `README.md` | Rule "10 per tool, 30 for git, ip, ufw, grep, htop, ps, apt, iperf3"; "240" becomes "410" | 1 line each |

All files use LF; `target/` and `dist/` are git-ignored. No Docker on the host: every check runs on GitHub Actions.

## Data format

`data/commands.tsv`: tab-separated, no header. Per tool: one 2-column syntax row, then 10 rows (30 for the 8 big tools) of `tool`, `command`, `description`, most useful first. The 7 grown tools keep their first 10 rows unchanged and in place; the 20 new rows follow them. `apt` is a new block right after `ps`.

```
apt	apt [OPTION]... COMMAND [PACKAGE]...
apt	sudo apt install PACKAGE	Install a package
```

Placeholders are UPPERCASE words, never `<file>` (bash reads that as a redirect). Prefix `sudo` where needed (apt install/remove/update, ufw, ip changes). Write for Debian.
**Placeholder rule** (command column of built-ins only): a maximal run of `A-Z 0-9 _` that starts with `A-Z`, is at least 2 chars, does not follow `-` (`curl -LO`), and is not in `const LITERALS = [NR, NF, END, HEAD, MEM, CPU, PERCENT_MEM, PERCENT_CPU]`. So `USER@HOST` gives `USER`,`HOST`; `HOST_PORT:CONTAINER_PORT`, `'*.EXT'`, `PID1,PID2`, `IP/24`, `ARCHIVE.tar.gz` work; `-C`, `Content-Type`, `$1`, `HEAD~1`, `HEAD@{1}`, `%MEM`, `100M`, `-f M`, `http_code`, `'%s'`, `sudo` are literal. Syntax rows are never filled.
**New rows add no literals**: never write an uppercase run that is not a placeholder. Avoid `ORIG_HEAD`, `FETCH_HEAD` (use `HEAD@{1}`, `@{u}`), htop sort keys other than `PERCENT_MEM`/`PERCENT_CPU` (`M_RESIDENT`, `TIME`, `STATE`, `PID`), mixed case like `OpenSSH` (gives `SSH`; use `22/tcp`), and uppercase regex text like `'ERROR|WARN'`. New placeholder names (e.g. `PACKAGE`, `COMMIT`, `TAG`, `REMOTE`) are added to the pinned list in the unit test.

`$XDG_DATA_HOME/bashpedia/bookmarks.tsv` (unset or empty: `~/.local/share`): `command`, optional tab + `description`, e.g. `make test<TAB>Run the project's tests`. Every nonblank line is a command.

## Behavior

**Install**: the `dist` target writes `bashpedia`, `bashpedia.bash`, `install.sh` (CI artifact `bashpedia-linux`). `sh install.sh` (no sudo) `cd`s to its folder, `install -m 755/644` into `~/.local/lib/bashpedia/`, appends `source ~/.local/lib/bashpedia/bashpedia.bash` to `~/.bashrc` unless present (`grep -qxF`, leading newline). `bashpedia.bash` returns 0 if `$-` lacks `i`; `bashpedia()` runs the binary beside the file; `__bashpedia` pipes `HISTTIMEFORMAT= history` in, sets `READLINE_LINE` and `READLINE_POINT=999999999`, returns 0 on cancel.

**History**: newest first; a line starting with the next expected number is a new entry, else it continues the previous one; invalid UTF-8 replaced; skipped if stdin is a terminal. Each command is counted before de-duplicating into `Entry.uses: u32`.

**Entries**: history, then saved (replacing the same `cmd` in history and keeping its `uses`), then built-ins in file order. A built-in's `uses` = `uses` of the entry with identical `cmd` (exact text only).

**Ranking**: split the query on whitespace; lowercase per char (first char of `char::to_lowercase`) so lowered text has the same char count. Every term must match; scores are summed. Sort key, descending, stable: `(score, (uses + 1).ilog2())`; the second part is 0 for an empty query, which stays pure newest first. Buckets: never run 0, 1-2 runs 1, 3-6 runs 2, 7-14 runs 3. A higher score always wins; recency (then file order) decides within a bucket.

| Term | Score | Highlighted chars |
|---|---|---|
| equals the built-in's tool, or a whole word of a saved command | 4 | first word-start occurrence in the command, else first occurrence, else none |
| substring at a word start / elsewhere in the command | 3 / 2 | that same occurrence |
| substring of the description | 1 | first occurrence in the description |
| letters in order within one word, same first letter (`dkr`) | 0 | the greedily matched letters of the first such word |

`score` returns the score and the char indices (description indices offset by the command's char count); `rank` keeps the union per entry.

**Screen**: row 1 `> query`; rows `* ` built-in, `+ ` saved, `  ` history, command padded to 46, then `# description` in dark cyan; selected row reversed. Rows are built char by char and clipped to the width by chars; matched chars get `Underlined` then `NoUnderline` (never a full reset). Last row (height > 2), yellow: after Ctrl+S `Saved`, `Removed` or `Cannot save: REASON`; else `Syntax: ...` of the selected command's first known tool; else `Enter insert, Ctrl+S save/remove, Esc cancel`. Control characters display as spaces but insert unchanged.

**Fill** (built-ins only): Enter/Tab on a built-in with placeholders opens fill for its distinct names, in order of first appearance. Row 1 `NAME> value`; one row = the command with earlier values substituted, reversed, the current name underlined; last row `Fill NAME (i/n): Enter next, empty keeps it, Esc back`.
- Typing, paste, Backspace and Ctrl+U edit the value. Enter/Tab accepts it; empty keeps `NAME` as text. After the last, print the result and exit 0.
- Esc: back to the previous placeholder with its value restored; on the first, back to the list with query and selection unchanged. Ctrl+C/G cancel everything (exit 1). Up/Down/Ctrl+S do nothing.
- Substitution walks the placeholder runs, never `str::replace` (`HOST` must not hit `JUMP_HOST`). Values are inserted verbatim and never executed; quoting is the user's job.

**Ctrl+S**: saves the selected history command or removes a saved one; refuses built-ins and commands with control characters; rereads the file, drops lines with that command, appends if saving, creates the folder, writes in place (new file 0600); invalid UTF-8 refuses to write. The list does not reorder until the query changes. **Other keys**: text and paste edit; Backspace; Ctrl+U clears; Up/Down, Ctrl+P/N move; Ctrl+R down; Enter/Tab select; Esc, Ctrl+C/G cancel.

## Decisions

- **Score first, then `ilog2` use bucket; empty query newest first**: frequency never buries a better match; rejected adding uses into the score, timestamps, most-used first.
- **Underline for matches, fill inside the UI, built-ins only**: readable in any palette, fills repeats once; rejected colors, cursor placement, filling history.
- **Deny list of 8 words + pinned placeholder names**: new data cannot silently add a literal; rejected `$`/`%` context rules.
- **Grow the data, not the code**: 30 rows is one file edit plus test edits; rejected a per-tool count column or a second "tips" file (format change, loader code).
- **Avoid uppercase literals in new rows rather than extend `LITERALS`**: zero code change; rejected adding `ORIG_HEAD`, `M_RESIDENT` etc. (list grows with every tip).
- **Append new rows after the old 10**: earlier rows win ties, so existing ranking and search tests keep their first hit; rejected re-sorting whole tools.
- **Run git and grep tests only**: git is already in the loop, grep is cheap and deterministic; rejected ip/ufw/apt (slow, system-changing), iperf3 (needs a server, timing-dependent) and ps/htop (output varies, htop is interactive).
- **Not in this stage**: other shells, config files, AI, ARM builds, description prompt.

## Acceptance checks

File in brackets; all run on GitHub Actions. `unit` = `cargo test` in the Dockerfile `build` stage.
1. [unit] `every_tool_has_one_syntax_row_and_10_or_30_commands`: 25 syntax rows; git, ip, ufw, grep, htop, ps, apt, iperf3 have exactly 30 commands, every other tool exactly 10; 410 commands; no duplicate command text.
2. [unit] Unchanged and passing: ranking (`GREP` top 10 all grep, `docker ps` -> `docker ps -a`, `dkr` docker, `zombie` ps, `qqqq` empty), highlight (`dkr` -> `[0, 3, 5]`, `zombie` description only, `ä` -> `[5]`), use counts (`a x`/`a y`, `beta` over `xbeta`).
3. [unit] Placeholders: sorted distinct names over all 410 built-ins equal the pinned list (updated with the new names only); `awk 'NR>=10 && NR<=20' FILE` -> `[FILE]`; `top -o %MEM`, `git reset --soft HEAD~1` -> `[]`; `ssh -J USER@JUMP_HOST USER@HOST` with `bob`, `gw`, empty gives `ssh -J bob@gw bob@HOST`.
4. [data] `awk -F'\t' 'NF==3{n[$1]++} END{for(t in n) print t, n[t]}'` prints 8 tools with 30 and 17 with 10; `wc -l` is 435; `git diff` shows only added lines inside the 7 grown tools; every new apt install/remove/update/upgrade/purge/autoremove, ufw and ip-changing row starts with `sudo`; no `<`/`>` placeholders.
5. [search.sh] Stage 3 checks still pass unchanged: use ranking (`beta`, `df`), no underline on empty query, `dkr` underlined, 20x6 window clip, `ssh -J` fill, `chmod +x` with `my file`, `END {print NR}` fills only `FILE`, `HEAD~1` and `%MEM` insert at once.
6. [smoke.sh, bookmarks.sh, distros.sh] Stage 2 checks still pass; `grep -rn` still needs Enter 3 times before `grep -rn 'PATTERN' DIR` appears.
7. [commands.sh, job `commands`] Every find, ss, systemctl, journalctl, tar, ssh, curl, df, du, chmod, git, **grep** and docker command runs as described; the loop reports none `never tested`.
