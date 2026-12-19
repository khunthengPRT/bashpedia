# Bashpedia backlog (2026-12-15, from docs/FEEDBACK.md)

Ranked by user value per line of code. Every new row also costs about 1 line in `tests/commands.sh` (CI fails on "never tested"), so rows cost little but are not free.

## Now

1. **Plain-English queries find something** (code, about 6 lines in `rank()` in `src/main.rs`)
   - Value: fixes 3 of 4 SEARCH-MISS. "who is on port 80", "restart nginx" and "kill process" return 0 hits today because every word must match. Rows can't fix that; this change makes every existing and future row easier to find.
   - Change: drop query terms that match no entry. If a dropped term exists, rows that have a placeholder rank first ("nginx" then finds `systemctl restart SERVICE`). No stopword list.
   - Agents: developer, then `tester` (search), then `reviewer`. No `architect`.
   - Done: unit tests in `ranking()` pass with `rank(&cmds, "who is on port 80")` containing `sudo ss -tlnp 'sport = :PORT'` in the top 5, `rank(&cmds, "restart nginx")[0].0.cmd == "sudo systemctl restart SERVICE"`, and `rank(&cmds, "qqqq")` still empty.
2. **Fix the wrong rows and swap git padding for daily git** (data only, row count unchanged)
   - Value: stops users copying traps (`ufw default deny outgoing` without a warning, `IP/24`, `du -sh *`, `ps aux | grep | grep -v grep`, `apt list --installed | grep`). Also adds `git clone URL`, `git switch BRANCH`, `git push -u origin HEAD` and `git reset --hard origin/BRANCH` in place of the weakest git rows.
   - Agents: developer, then `tester` (data), then `reviewer`.
   - Done: each FEEDBACK `WRONG data/...` line except :279/:90 (they wait on the quota decision) is resolved. `git clone URL` is in the file and CI `commands` passes with no "never tested".
3. **Add tail, kill, chown, rsync, free** (data only, after the user's quota decision below)
   - Value: these are the top 5 MISSING-TOOL items, and admins type them daily. Today "kill process", "change owner" and "copy file to server" find nothing useful.
   - Agents: developer, then `tester` (data), then `reviewer`.
   - Done: the README count matches `wc -l data/commands.tsv`. `rank(&cmds, "follow log")` returns a `tail -f` row. CI `commands` passes.

## Decided: per-tool quota

The user chose: at most 10 rows per tool, and grow by adding tools. The 8 tools with 30 rows were cut to 10, and tail, kill, chown, rsync, free, lsof, lsblk, dig, crontab and ln were added (35 tools, 350 rows). Then taskset, tee, tmux, vim, vimdiff, cron (system jobs) and huge pages (under sysctl): 42 tools, 420 rows. Search now falls back to the rows that match the most words, where a placeholder can stand for one missing word.

## Next

- Fix "update packages": reword the `sudo apt update` description to say "packages" (1 row).
- Selftest `--host`: probe `curl --help all` and `ps --help all`. That judges 38 of the 56 SKIP rows (2 lines).
- More missing commands as rows: `journalctl -xeu`, `ssh-keygen -R`, docker compose logs/down, `systemctl edit/cat/list-timers`.
- New tools at small counts: ln, lsof, crontab, lsblk, dig, usermod, dmesg.

## Later

- Tools used less often: openssl, netplan, timedatectl, uptime/last, unzip, watch.
- The customer reruns the UI and `selftest.sh ubuntu:24.04` with Docker (both UNTESTED today).

## Cut

- Stopword list in ranking: Now 1 covers it without keeping a word list.
- `curl --json` row rewrite: the current row works, and this is style only.
- Package-name hints for MISSING in selftest.sh: it needs a map for 3 tools, and `apt`'s "command not found" hint already gives the package.
- Swapping ifconfig for netplan: a whole tool with new tests. Instead, add "(apt install net-tools)" to the syntax row description and make the paths consistent, as part of Now 2.

## Process

1. **Pin the runner and check it first.** Use `runs-on: ubuntu-24.04` instead of `ubuntu-latest`, and before writing CI checks have `tester` read the runner image's tool versions (apt 3, IPv6 localhost). 3 of 5 rounds on PR #2 failed on runner differences that only CI could reveal, at 11-24 min each.
2. **Coverage check without CI.** Move the "not in the data file" and "never tested" text checks out of `tests/commands.sh` (which refuses outside CI) into a script `tester` (data) runs locally before push. Harness mistakes then cost no CI round.
3. **Check `gh auth status` before the first push**, as step 0 of every batch. PR #2's first push failed because GitHub access wasn't connected.
