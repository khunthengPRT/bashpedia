# Bashpedia stage 4 plan (draft 1, for review by `tester`)

User asks: (1) "Capture users command history just like reverse search", (2) "Allow users to save cmd history to file",
(3) "make steps to build on native ubuntu machine as well rather than just on a docker image".

## Goals
1. **Own history**: every command run in any terminal is appended at once to `history.tsv`, so it survives HISTSIZE, `history -c` and terminals overwriting `~/.bash_history`. Ctrl+R lists it, newest first across all terminals.
2. **Export**: write the commands Ctrl+R would list (all, or matching a query) to a file, from the shell or with one key.
3. **Native build**: documented Ubuntu steps (no Docker) to test, build and install, proven by a CI job.

## Non-goals
Other shells; syncing between machines; encryption; size cap or rotation; cwd, exit status or duration (see questions); showing timestamps in the UI; editing entries; JSON or CSV export; packages (.deb); a Makefile.

## Behavior
- **Hook** (`bashpedia.bash`): `__bashpedia_log` is prepended to `PROMPT_COMMAND` (`name${PROMPT_COMMAND:+;$PROMPT_COMMAND}`, skipped if already present). It saves `$?` first and returns it, so later prompt code still sees the real status.
  - It reads `HISTTIMEFORMAT= history 1` and logs only if that text differs from the last call's. So whatever bash leaves out is left out here too: empty Enter, leading space (ignorespace), ignoredups, HISTIGNORE, `set +o history`, HISTSIZE=0. With erasedups, the number can stay the same while the text changes, so the whole line is compared, not the number.
  - The first call in a shell only records the baseline. If `history.tsv` does not exist yet, it runs the one-time import: `(HISTSIZE=-1; history -c; history -r; HISTTIMEFORMAT= history) | bashpedia --import`, so the whole `$HISTFILE` is read, not just HISTSIZE. It never sets HISTFILESIZE, because assigning that truncates the file.
  - Later calls take the command with `[[ $h =~ ^\ *[0-9]+[\ *]\ (.*) ]]`, escape it (`\` to `\\`, newline to `\n`) and append `printf '%(%s)T\t%s\n' -1 "$c" >> "$f"`, **only if `-f $f`**. A deleted file is never recreated with umask permissions; logging resumes in the next new shell, which imports again. There is no fork apart from the `$(history 1)` subshell.
- **Ctrl+R**: if `history.tsv` can be read, the entries come from it and stdin is ignored. Otherwise they come from the piped `history`, as today (the fallback). Uses are counted over all lines, then de-duplicated newest first. `__bashpedia` now calls `bashpedia -- "$READLINE_LINE"`, and `main` skips a leading `--`, so a prompt line `--export` stays a query.
- **Ctrl+D** (list UI): deletes every line whose command equals the selected one from `history.tsv`: reread, filter, write in place. It uses the same code as Ctrl+S, generalized to `rewrite(path, keep, append)`. The row disappears; a saved row stays as `+`. Messages: `Deleted` or `Cannot delete: REASON` (built-in: `it is built in`; no log: the OS error). Bash's own in-memory history and `~/.bash_history` are untouched.
- **`bashpedia --export [QUERY]`** prints to stdout the history and saved commands Ctrl+R would list for QUERY. Built-ins are left out. The list is reversed, so the best or newest is last, like `history`. Each command is one item, and multi-line commands are written as they are. The shell decides overwrite safety: `bashpedia --export docker > docker.txt` honours `set -o noclobber`. Exit 0, also when nothing matches (empty output).
- **Ctrl+O** (list UI): writes the same text for the current query to `~/bashpedia-export-EPOCH.txt`, `create_new` with mode 0600, never overwriting. Message `Exported N to ~/bashpedia-export-EPOCH.txt` or `Cannot export: REASON`.
- **Hint row**: `Enter insert, ^S save, ^D delete, ^O export, Esc cancel` (52 chars, clipped as today).
- **Native Ubuntu** (README.md, section `Build on Ubuntu`, one fenced block that CI runs literally):
  ```bash
  sudo apt-get update && sudo apt-get install -y build-essential curl git
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
  . "$HOME/.cargo/env"
  cargo test --locked && cargo build --release --locked
  sh install.sh
  ```
  `install.sh` gains `bin=bashpedia; [ -f "$bin" ] || bin=target/release/bashpedia`, so it works from the repo root as well as from `dist/`.

## Data format and locations
`$XDG_DATA_HOME/bashpedia/history.tsv` (unset or empty: `~/.local/share`), next to `bookmarks.tsv`. Mode 0600, created only by `--import`; the folder is created as for bookmarks. Oldest line first, append-only except Ctrl+D. There is no header. Two columns: `time` (Unix seconds; 0 = imported) and the escaped `command` (last column, so tabs in it survive):
```
1765600000	git commit -m "fix\\nbuild"\nmake test
```
That is `git commit -m "fix\nbuild"`, a newline, then `make test`. Lines without a tab, or with a non-numeric time, are skipped. Invalid UTF-8 is replaced, as for history. Future columns go between `time` and `command`.

## Changes per file (budget = lines after the change)
| File | Change | Budget |
|---|---|---|
| `src/main.rs` | `parse` (history text to commands, oldest first) split out of `history`, which then counts and de-duplicates a `Vec<String>`; `data_path(name)` replaces `saved_path`; `escape`/`unescape`; load the log; `--import`; `--` and `--export`; `toggle` becomes `rewrite`, used by Ctrl+S and Ctrl+D; Ctrl+O; about 25 lines of new unit tests | 440 |
| `bashpedia.bash` | `__bashpedia_log`, PROMPT_COMMAND prepend, `--` | 22 |
| `install.sh` | `bin=` fallback to `target/release/` | 13 |
| `Cargo.toml` | `rust-version = "1.88"` (let-chains need 1.88; edition 2024 needs 1.85) | 8 |
| `README.md` (new) | What it is, Docker build, `Build on Ubuntu` block, keys | 35 |
| `tests/history.sh` (new) | Checks 6 to 12 below, run in the image | 45 |
| `.github/workflows/build.yml` | Step for `history.sh`; new job `native` (ubuntu-latest, no Docker) | 40 |
| `tests/distros.sh` | One check that `history.tsv` grows on ubuntu 18.04 (bash 4.4) | +2 |

No new crates. The epoch for Ctrl+O comes from `SystemTime::now()`.

## Decisions
- **PROMPT_COMMAND plus `history 1`**: it inherits all of bash's ignore rules for free and runs after the command. Rejected `trap DEBUG`: it fires for every simple command and pipeline part, sees commands before HISTIGNORE applies, and clashes with other users of the trap.
- **Append from bash, not the binary**: no process start per prompt. Rejected `bashpedia --log` per command (about 1 ms exec plus file open on every prompt).
- **Log replaces stdin when present**: no double-counted uses. Rejected merging both (counts every session command twice).
- **One import via `history -r` in a subshell**: bash itself parses multi-line entries and `#epoch` lines. Rejected parsing `~/.bash_history` in Rust (it duplicates bash's rules).
- **Time column only**: it cannot be backfilled later, and it costs one builtin `printf`. Rejected cwd and exit status in stage 4 (unused by any feature yet).
- **Escaped TSV lines**: grep, sed, tail and an editor work on it. Rejected NUL-separated records (not human-editable) and JSON (needs a crate).
- **Export to stdout**: redirect, noclobber and pipes come free. Rejected `--export FILE` with our own overwrite prompt.
- **Ctrl+O to a new timestamped file**: no filename prompt UI. Rejected a filename prompt (more UI code).
- **rustup, not apt cargo**: Ubuntu 24.04's apt rustc is 1.75, below 1.88. Rejected pinning the versioned `rustc-1.8x` packages (they differ per release).
- **Steps in README, run literally by CI** (the `bash` block is extracted with `sed`): docs cannot drift. Rejected a Makefile or `build.sh` (one more file that duplicates cargo).

## Risks
- Concurrent writes. Appends from many terminals use O_APPEND, and one line is one write, so they do not interleave in practice. A Ctrl+D rewrite racing an append from another terminal can drop that one appended line.
- Speed at 100k+ lines (about 5 MB): load plus `lower` should take under 100 ms, and `rank` per key is linear. Check 11 measures it; if it is slow, cap the history entries ranked per key in stage 5.
- Secrets: anything bash records is now also kept in plain text (0600), and kept longer than in `~/.bash_history`. Ctrl+D and leading space are the remedies; the README says so.
- Behavior change: `history -c` no longer hides commands from Ctrl+R, and smoke.sh line 7 relies only on the saved row. Users who expect per-session Ctrl+R now see all terminals.
- An existing `PROMPT_COMMAND` array (bash 5.1+): prepending edits element 0 only, which is fine. A user who resets PROMPT_COMMAND after sourcing stops logging.
- Disk grows without bound (about 50 bytes per command). The user can trim with `sed`.
- The native job downloads rustup over the network; a flaky download fails CI, not the product.

## Implementation steps (each lands alone and stays green)
1. Refactor `history` into `parse` + count/de-duplicate; `data_path`. No behavior change; existing tests pass.
2. `escape`/`unescape`, load `history.tsv` in place of stdin when it can be read, and `--import`. Unit tests 1 to 3.
3. The hook in `bashpedia.bash` and `--`. `tests/history.sh` checks 6 to 10; the distros.sh line.
4. Ctrl+D through `rewrite`, and the hint row. Unit test 4; check 12.
5. `--export` and Ctrl+O. Unit test 5; check 13.
6. `rust-version`, the install.sh fallback, README, job `native`. Check 14.

## Acceptance checks
1. [unit] Escaping round-trips `a\tb`, `printf 'x\ny'` (literal backslash) and a real two-line command. `unescape(escape(s)) == s`.
2. [unit] Log text `0\tls`, `5\tls`, `junk`, `7\techo a\nb` gives newest first `["echo a\nb", "ls"]`, with `ls` 2 uses and `junk` skipped.
3. [unit] `--import` of `    1  a\n    2  b\n` creates `new/history.tsv` with mode 0600 and content `0\ta\n0\tb\n`.
4. [unit] `rewrite` deleting `ls` keeps the other lines in order; on a built-in it errors.
5. [unit] Export text for entries `[b, a, built-in]` is `a\nb\n`, without the built-in.
6. [history.sh] Fresh user whose `~/.bash_history` has `echo old1`, `echo old2`: open bash. `history.tsv` exists, mode 600, and starts with `0\techo old1`.
7. [history.sh] Session `a` runs `echo from-a`; session `b` runs `echo from-b`; Ctrl+R in `a` with an empty query: row 2 is `  echo from-b`. The file's last two times are > 0.
8. [history.sh] With `HISTCONTROL=ignorespace HISTIGNORE=pwd`, ` echo secret`, `pwd` and an empty Enter add no line (`wc -l` unchanged). `echo "one` / `two"` adds one line containing `\n`, and Ctrl+R `two` then Enter puts both lines on the prompt. Nothing runs.
9. [history.sh] With `PROMPT_COMMAND='echo st=$?'` set before `source`, running `false` shows `st=1`. Sourcing twice leaves one `__bashpedia_log` in `$PROMPT_COMMAND`.
10. [history.sh] `history -c; clear`, Ctrl+R `from-a`: sees `echo from-a`. `rm` the file, then `echo gone`: no file is recreated, and Ctrl+R still lists `echo gone` (stdin fallback). Prompt line `--export`, Ctrl+R: sees `> --export`.
11. [history.sh] 100k lines `0\techo nN`: `__bashpedia_log` run 100 times takes < 2 s. Ctrl+R, type `n99999`: within one `keys` (1 s) row 2 is `  echo n99999`.
12. [history.sh] Ctrl+R `deleteme`, Ctrl+D: sees `Deleted`, and the row is gone; the file has no `deleteme` and the same other lines. On `* grep -rn` it sees `Cannot delete: it is built in`.
13. [history.sh] `bashpedia --export > /tmp/e`: the last line is the newest command, and there is no `* ` row text. `bashpedia --export from- > /tmp/f` has exactly `echo from-a`, `echo from-b`. After `set -o noclobber`, `bashpedia --export > /tmp/e` fails with `cannot overwrite`. Ctrl+R `from`, Ctrl+O: sees `Exported 2 to`; the file has mode 600; a second Ctrl+O in the same second shows `Cannot export`.
14. [build.yml job `native`, ubuntu-latest] `sed -n '/^```bash$/,/^```$/p' README.md | sed '1d;$d' | bash -ex` succeeds. Then `~/.local/lib/bashpedia/bashpedia --export </dev/null` exits 0, and `grep -cx 'source ~/.local/lib/bashpedia/bashpedia.bash' ~/.bashrc` is 1.
15. [all existing] smoke.sh, bookmarks.sh, search.sh, distros.sh and unit tests from stage 3 still pass unchanged; the bookmarks.sh `Cannot save` and hint texts are unaffected.

## Questions for the user (recommended default in brackets)
1. Should Ctrl+R show all terminals' history newest first, or this terminal's first? [All terminals: that is what "capture" buys.]
2. Also record the working directory and exit status for later features (filter by folder, hide failures)? [No in stage 4; time only.]
3. Should export include saved bookmarks, and should it keep duplicates and timestamps? [Include saved; unique; commands only.]
4. Ctrl+O to a timestamped file in `~`, or skip the key and keep only `--export`? [Keep Ctrl+O; 6 lines.]
5. Should the native CI also run on ubuntu-22.04? [No: rustup is distro-independent, and distros.sh already covers bash 4.4 to 5.2.]
6. A size cap on `history.tsv`? [No in stage 4; revisit if check 11 is slow.]
