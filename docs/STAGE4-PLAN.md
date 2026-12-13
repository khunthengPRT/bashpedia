# Bashpedia stage 4 plan (final, after review by `tester`)

User asks: (1) "Capture users command history just like reverse search", (2) "Allow users to save cmd history to file",
(3) "make steps to build on native ubuntu machine as well rather than just on a docker image",
(4) "using control r, does it mean users need to replace the native reverse search? What if we let users bind different hot keys?"

## Goals
1. **Own history**: every command run in any terminal is appended at once to `history.tsv`, so it survives HISTSIZE, `history -c` and terminals overwriting `~/.bash_history`.
2. **Export**: write the commands Ctrl+R would list (all, or matching a query) to a file, from the shell or with one key.
3. **Native build**: documented Ubuntu steps (no Docker) to test, build and install, proven in a clean Ubuntu in CI.
4. **Hotkey choice**: Ctrl+R by default; `BASHPEDIA_KEY` moves Bashpedia elsewhere and leaves native Ctrl+R alone.

## Non-goals
Other shells; sync; encryption; size cap or rotation; cwd, exit status or PIPESTATUS; timestamps in the UI; undo; JSON/CSV; .deb packages; a Makefile; handing off from the UI to native search (`bind -x` cannot chain a readline command).

## Hotkey verdict
- **Keep Ctrl+R as the default.** It is the muscle memory the user named ("just like reverse search"), and fzf, atuin and mcfly do the same. Bashpedia already covers most of what native search does. What is lost: editing the line in place while searching, and forward search (Ctrl+S, usually eaten by IXON anyway).
- **Add `BASHPEDIA_KEY`** (default `\C-r`), set in `~/.bashrc` before the `source` line. If it is set, native Ctrl+R is untouched. Free keys are rare, and every candidate clashes with something: Ctrl+T (fzf, transpose), Ctrl+A/B (screen/tmux), Ctrl+S/Q (IXON), Ctrl+O, Ctrl+G, Ctrl+Space (NUL), Alt+R (revert-line, Option-as-Meta, vi-insert timeout), Ctrl+X Ctrl+R (re-read-init-file). So the README recommends none, and suggests `\C-xb` as an example.
- **Validation**: the value must start with `\C-` or `\e`, otherwise there is one warning on stderr and `\C-r` is used. Without the check, `x` would bind the letter x and break typing.
- **README tip**: users who keep Bashpedia on Ctrl+R can still reach native search with `bind '"\C-x\C-s": reverse-search-history'`. That is a documentation line, not code.
- **Keys inside the UI**: here readline and IXON do not apply (raw mode), so the only risk is habit. Ctrl+O is safe (nobody presses it inside a search). Ctrl+D is the habitual "exit" key, so delete **requires two presses in a row**. The first press only shows a warning, so a habitual Ctrl+D deletes nothing.

## Behavior
- **bashpedia.bash** (sketch; exact code is the developer's):
  ```bash
  __bashpedia_file() { f=${XDG_DATA_HOME:-$HOME/.local/share}/bashpedia/history.tsv; } # every call: XDG may change
  __bashpedia_log() {
    local s=$? h c b='\' f; __bashpedia_file; h=$(HISTTIMEFORMAT= history 1)
    if [[ -z ${__bashpedia_last+x} ]]; then # first prompt of this shell: baseline, one import attempt
      [[ -e $f ]] || (HISTSIZE=-1; history -c; history -r; HISTTIMEFORMAT= history) | bashpedia --import
    elif [[ ${__bashpedia_ran+x} && $h != "$__bashpedia_last" && -f $f && $h =~ ^\ *[0-9]+[\ *]\ (.*) ]]; then
      c=${BASH_REMATCH[1]}; c=${c//"$b"/"$b$b"}; c=${c//$'\n'/"$b"n}; printf '%(%s)T\t%s\n' -1 "$c" >> "$f"
    fi
    __bashpedia_last=$h; unset __bashpedia_ran; return $s
  }
  ```
  - Install (skipped if `BASHPEDIA_HISTORY=0`, or if `__bashpedia_log` is already in `${PROMPT_COMMAND[*]-}`): prepend `__bashpedia_log` plus a **newline** to PROMPT_COMMAND (element 0 if it is an array), and `PS0+='${__bashpedia_ran:=}'` (expands to nothing, and marks that a command ran; bash 4.4+).
  - It logs only if a command ran (PS0) **and** `history 1` changed. So it skips what bash skips (empty Enter, leading space, ignoredups, HISTIGNORE, `set +o history`), and an empty Enter after `history -n` does not re-log another terminal's line. Comparing the whole line handles erasedups.
  - It never sets HISTFILESIZE (assigning it truncates the file). It appends only if `-f $f`, so a deleted file is never recreated with umask permissions.
  - Import runs once per shell, at the baseline. If it fails, the file stays missing, the hook counts as inactive, and Ctrl+R uses the fallback. It is never retried in that shell.
- **Ctrl+R** (`__bashpedia`): the hook is *active* if `__bashpedia_log` is in `${PROMPT_COMMAND[*]-}`, `$PS0` has `__bashpedia_ran`, `[[ -o history ]]` and `-f $f`. Active: `bashpedia -- "$READLINE_LINE" </dev/null`. Otherwise it pipes `HISTTIMEFORMAT= history` as today. That covers terminals open during an upgrade, PROMPT_COMMAND reset later in the rc file, nested shells and `set +o history`. The binary uses stdin if it has any history line, else `history.tsv`. The list stays **newest first across all terminals**.
- **Binary arguments are parsed first**: `--import`, `--export [QUERY]`, `-- QUERY`, or legacy `QUERY`. Stdin is read only for `--import` and the UI, never for `--export`.
- **Ctrl+D** (UI): first press shows `Press Ctrl+D again to delete from history`; any other key disarms it. The second press removes every line whose command field is byte-equal to `escape(cmd)`. It writes a 0600 temp file in the same folder, then `rename`s it, and other lines keep their raw bytes. The row disappears (a saved row stays as `+`).
  - Messages: `Deleted N`; `Cannot delete: it is built in`; `Cannot delete: not in history.tsv` (also for rows read back with lossy UTF-8); `Cannot delete: <OS error>`.
  - Bash's own history and `~/.bash_history` are untouched.
  - Ctrl+S keeps its in-place write: rename would ignore a read-only `bookmarks.tsv`.
- **`bashpedia --export [QUERY]`** prints to stdout the history and saved commands Ctrl+R lists for QUERY, without built-ins. The list is reversed, so the newest or best is last, like `history`. Multi-line commands are written as they are, and the exit status is 0 even when nothing matches. `>` and `noclobber` belong to the shell. For scripts and cron (no shell function): `~/.local/lib/bashpedia/bashpedia --export`.
- **Ctrl+O** (UI): writes the same text for the current query to the first free name among `~/bashpedia-export.txt`, `~/bashpedia-export-2.txt`, `-3` and so on. It opens with `create_new` and mode 0600, and never overwrites. Messages: `Exported N to ~/bashpedia-export-2.txt` or `Cannot export: REASON`.
- **Hint row**: `Enter insert, ^S save, ^D delete, ^O export, Esc cancel` (55 chars, clipped as today).
- **Native Ubuntu**: README.md section `Build on Ubuntu`, a fence tagged `bash ubuntu` at column 0:
  ```
  sudo apt-get update && sudo apt-get install -y build-essential curl git
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
  . "$HOME/.cargo/env"
  cargo test --locked && cargo build --release --locked
  sh install.sh
  ```
  `install.sh` gains `bin=bashpedia; [ -f "$bin" ] || bin=target/release/bashpedia`, so it works from the repo root and from `dist/`.

## Data format and locations
`$XDG_DATA_HOME/bashpedia/history.tsv` (unset or empty: `~/.local/share`), next to `bookmarks.tsv`, mode 0600. Oldest line first; appended by the hook; rewritten only by Ctrl+D (temp + rename). Records are split on `\n` only (not Rust `lines()`, which would strip a `\r`). There is no header. Two columns: `time` (Unix seconds; 0 = imported) and `command`, escaped `\` to `\\` and newline to `\n`, last so tabs survive:
```
1765600000	git commit -m "fix\\nbuild"\nmake test
```
That is `git commit -m "fix\nbuild"`, a newline, then `make test`. Lines without a tab, or with a non-numeric time, are skipped; invalid UTF-8 is read lossily. Future columns go between `time` and `command`.
`--import` writes `history.tsv.PID.tmp` (0600), then `fs::hard_link`s it into place and removes the temp. If the link fails with EEXIST, another shell won the race: exit 0 quietly.

## Changes per file (budget = lines after the change)
| File | Change | Budget |
|---|---|---|
| `src/main.rs` | Arguments first; `parse` split from `history`; `data_path(name)`; `escape`/`unescape`; load stdin-or-log; `--import` (hard_link); `--export`; Ctrl+D (two presses, temp + rename); Ctrl+O (`-N` names); about 30 lines of new unit tests | 450 |
| `bashpedia.bash` | Hook, install guard, `BASHPEDIA_KEY` plus check, `BASHPEDIA_HISTORY`, active test, `--` | 28 |
| `install.sh` / `Cargo.toml` | `bin=` fallback / `rust-version = "1.88"` (let-chains; edition 2024 needs 1.85) | 13 / 8 |
| `README.md` (new) | What it is, Docker build, `Build on Ubuntu`, keys, `BASHPEDIA_KEY`, `BASHPEDIA_HISTORY`, privacy note | 45 |
| `tests/history.sh` (new) | Checks 7 to 14, run in the image | 55 |
| `tests/native.sh` (new) | Runs in `ubuntu:24.04`: a sudo user runs the README block, then the checks in 16 | 15 |
| `tests/bookmarks.sh` | Lines 17-19: type `from-t` / `from-u` before Ctrl+S (the shared log puts the other pane's command first) | same |
| `tests/distros.sh`, `tests/smoke.sh` | Escaping on 18.04 (bash 4.4) and debian 13 (bash 5.2); `BASHPEDIA_KEY` checks | +4, +3 |
| `.github/workflows/build.yml` | `history.sh` step; job `native`: `docker run ubuntu:24.04` with `tests/native.sh` | 42 |

No new crates. The epoch comes from `SystemTime` only inside `--import`'s temp name: the PID is enough.

## Decisions
- **PROMPT_COMMAND + PS0 + `history 1`**: bash's ignore rules come free, and only commands that ran are logged. Rejected `trap DEBUG` (fires per pipeline part, sees commands before HISTIGNORE, clashes with other users of the trap).
- **Append from bash**: no process start per prompt. Rejected `bashpedia --log` per command.
- **`__bashpedia` chooses log or pipe**: a session's own commands never vanish when the hook is off. Rejected "log whenever the file exists" (loses commands in unhooked shells).
- **Global newest first**: this is what "capture from every terminal" buys. Rejected session-first ranking (needs both sources merged and uses de-duplicated); tests adapt instead.
- **Import via `history -r` in a subshell, then hard_link**: bash parses its own file, and racing panes produce one copy. Rejected parsing `~/.bash_history` in Rust, and `create_new` straight to the final path (a reader could see half a file).
- **Escape with quoted variables**: identical on bash 4.4 to 5.2, and immune to `patsub_replacement` `&`. Rejected backslashes in the replacement text.
- **Ctrl+D: temp + rename, two presses**: a crash or full disk cannot empty the history, and a reflex press is harmless. Rejected in-place truncate (it can lose everything) and an undo stack.
- **Export to stdout; Ctrl+O to the first free `-N` name**: no filename prompt and never overwrites. Rejected `--export FILE` plus our own overwrite prompt, and epoch-named files (unreadable, collide within a second).
- **rustup, checked in a clean `ubuntu:24.04` container plus `cargo +1.88 build`**: apt's rustc on 24.04 is 1.75; the GitHub runner already has cargo, so running there proves nothing. Rejected a plain ubuntu-latest job, and testing on 22.04 (rustup is distro-independent; distros.sh covers bash 4.4 to 5.2).
- **README block extracted by the tag `bash ubuntu`, failing if empty**: docs cannot drift, and other bash blocks are never run. Rejected a Makefile or `build.sh`.

## Risks
- Concurrent writes: one-line `>>` appends do not interleave. An append landing between Ctrl+D's read and its rename is lost (one line, never the file).
- Restoring `$?` with `return $s` under `set -e` might end a shell after `! true`. Check 10 decides; the fallback is to append the hook last instead of prepending it.
- The hook replaces PIPESTATUS for later PROMPT_COMMAND parts. Another tool that overwrites PS0 after sourcing turns the log off, and the pipe fallback still works.
- Upgrade window: a terminal with the old `__bashpedia` that searches for the literal line `--export` inserts the export text (never runs it).
- Speed at 100k+ lines: check 13 measures it. If it is slow, cap the ranked entries in stage 5.
- Secrets: the log keeps what bash keeps, in plain text (0600) and for longer. Remedies: leading space, Ctrl+D, `BASHPEDIA_HISTORY=0`. Deleting `history.tsv` re-imports `~/.bash_history`, which can bring back Ctrl+D'd lines (README says so).
- With `history -n` sharing in PROMPT_COMMAND, a command bash ignores (leading space, ignoredups) right after another terminal's line was loaded logs that line a second time. HISTCMD cannot tell the two apart (tried); accepted.
- Disk grows by about 50 bytes per command, with no cap. The native job downloads rustup (network flakes fail CI, not the product).

## Implementation steps (each lands alone and stays green)
1. Arguments first; `parse` + count; `data_path`. No behavior change. Unit tests from stage 3 pass.
2. `escape`/`unescape`, stdin-or-log loading, `--import` (hard_link), `--export`. Unit tests 1 to 3 and 5.
3. Hook, active test, `BASHPEDIA_HISTORY`; adapt bookmarks.sh 17-19. Checks 7 to 11, 13, 15.
4. `BASHPEDIA_KEY` with validation, and README key section. Check 6.
5. Ctrl+D (two presses) and the hint. Unit test 4; check 12.
6. Ctrl+O. Check 14.
7. `rust-version`, install.sh fallback, README Ubuntu block, `native.sh` and the job. Check 16.

## Acceptance checks
1. [unit] `unescape(escape(s)) == s` for `a\tb`, `x\\ny` (literal backslash), a two-line command, `a & b`, and `a\rb`.
2. [unit] Log `0\tls`, `5\tls`, `junk`, `7\techo a\nb` gives newest first `["echo a\nb", "ls"]`; `ls` has 2 uses.
3. [unit] `--import` of `    1  a\n    2  b\n` creates `history.tsv` 0600 = `0\ta\n0\tb\n`. A second import into an existing file returns Ok and leaves it unchanged.
4. [unit] Delete `ls` from a file that also has an invalid UTF-8 line: other lines are byte-identical, the mode is 0600, and no temp file is left. A built-in errors.
5. [unit] Export of entries `[b, a, built-in]` is `a\nb\n`.
6. [distros.sh] `bind -X` lists `"\C-r"` with `__bashpedia`. [smoke.sh] `BASHPEDIA_KEY='\C-xb'`: `C-x b` opens Bashpedia, `C-r` shows `(reverse-i-search)`. `BASHPEDIA_KEY=x`: a warning, typing `x` types x, Ctrl+R opens Bashpedia.
7. [history.sh] A user with `~/.bash_history` lines `echo old1`, `echo old2` opens 2 panes at once: one `history.tsv`, mode 600, holding `echo old1` exactly once.
8. [history.sh] Pane `a` runs `echo from-a`, pane `b` runs `echo from-b`; Ctrl+R in `a`, empty query: row 2 is `  echo from-b`; the file's last two times are > 0.
9. [history.sh] `HISTCONTROL=ignorespace HISTIGNORE=pwd`: ` echo secret`, `pwd` and empty Enter add no line. With `PROMPT_COMMAND+=$'\n''history -a; history -n'` in both panes, an empty Enter in `a` after `b` runs a command adds no line. `echo "one` / `two"` adds one line containing `\n`; Ctrl+R `two`, Enter puts both lines back, and nothing runs.
10. [history.sh] `set -eu` with `PROMPT_COMMAND=('echo st=$?')` set before `source`: `false; :` then `! true` shows `st=1` and the shell lives. Sourcing twice leaves one `__bashpedia_log`.
11. [history.sh] `history -c; clear`, Ctrl+R `from-a`: found. `rm` the file, run `echo gone`: no file appears and Ctrl+R lists `echo gone` (pipe fallback). `export XDG_DATA_HOME=/tmp/xdg`, `echo xdg`: Ctrl+R lists it, the old file lacks it. Prompt line `--export`, Ctrl+R: sees `> --export`.
12. [history.sh] Ctrl+R `deleteme`, Ctrl+D: sees `Press Ctrl+D again`, and the file is unchanged. Ctrl+D: sees `Deleted 1`, the row is gone, and other lines are unchanged. Ctrl+D, Down, Ctrl+D deletes nothing. On `* grep -rn`, twice: `Cannot delete: it is built in`.
13. [history.sh] 100k lines `0\techo nN`: 100 calls of `__bashpedia_log` take < 2 s; Ctrl+R `n99999` shows `  echo n99999` within one `keys`. `sleep 5 | bashpedia --export` ends within 1 s.
14. [history.sh] `bashpedia --export from- > /tmp/f` holds exactly `echo from-a`, `echo from-b`. Under `noclobber`, `> /tmp/f` fails with `cannot overwrite`. `touch ~/bashpedia-export.txt`; Ctrl+R `from`, Ctrl+O: sees `Exported 2 to ~/bashpedia-export-2.txt`, mode 600; the pre-made file is still empty.
15. [distros.sh] On ubuntu 18.04 and debian 13, `echo 'a\b' & x` (a tab inside, then `wait`) is logged so that Ctrl+R inserts it byte for byte.
16. [native.sh, job `native`] In `ubuntu:24.04`, the user `u` (sudo NOPASSWD) runs the `bash ubuntu` block (the extract must be non-empty) with `bash -ex`, then `rustup toolchain install 1.88 --profile minimal && cargo +1.88 build --locked`. `~/.local/lib/bashpedia/bashpedia --export </dev/null` exits 0; `~/.bashrc` has the source line once.
17. [all] smoke.sh, search.sh, distros.sh and the stage 3 unit tests still pass; bookmarks.sh passes with lines 17-19 changed as above.

## Review log (tester draft-1 critique)
1. Adapted: global order kept, bookmarks.sh 17-19 query first; "unchanged" claim dropped.
2. Adopted: `__bashpedia` decides log or pipe; legacy-binary `--export` listed in Risks.
3. Adopted: quoted-variable escaping, split on `\n`, check 15 on bash 4.4 and 5.2.
4. Adopted: hard_link import. Retries were already once per shell; now stated.
5. Adopted with change: temp + rename over raw bytes. Byte-level matching makes the invalid UTF-8 refusal unnecessary (`not in history.tsv` instead).
6. Adopted: clean `ubuntu:24.04` container, non-root sudo user.
7. Adopted: `-N` suffix; tested with a pre-created file.
8. Adopted: PS0 marker plus the history comparison (both needed).
9. Adopted: `${x-}`, `${PROMPT_COMMAND[*]}`, newline separator, set -eu test; PIPESTATUS in Risks.
10. Adopted: arguments first, the `sleep 5 |` check, full path in README.
11. Adopted: path resolved per call; asserted in check 11.
12. Adopted: `cargo +1.88 build` in native.sh.
13. Adopted: `bash ubuntu` tag; empty extract fails.
- Hotkey: `BASHPEDIA_KEY` and tests adopted. Also: validation falls back to `\C-r` with a warning, Ctrl+D needs two presses, and a README tip restores native search.
- Tester's questions: `BASHPEDIA_HISTORY=0` is built in (1 line); delete-twice is decided above; hint length corrected to 55.

## Questions for the user (recommended default in brackets)
1. Ctrl+R lists all terminals newest first, or this terminal's commands first? [All terminals.]
2. Keep Ctrl+R as the default key, with `BASHPEDIA_KEY` to move it? [Yes.]
3. Also record the working directory and exit status, for future filters? [No, time only.]
4. Export: include saved bookmarks, drop duplicates and timestamps, keep the Ctrl+O key? [Yes to all.]
5. Is `BASHPEDIA_HISTORY=0` enough to opt out, or should it be a runtime toggle key? [The variable is enough.]
6. A size cap on `history.tsv`? [No in stage 4; revisit if check 13 is slow.]
