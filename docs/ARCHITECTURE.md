# Bashpedia: architecture (stage 4, self-test)

Stages 1-3 (list UI, ranking, fill, Ctrl+S bookmarks, history log, export, 410 built-ins) are implemented and **unchanged**; the unit tests and `tests/*.sh` pin their behavior. Stage 4 adds `selftest.sh`: users start it after installing, walk away, and read `~/bashpedia-selftest.txt`, which lists the built-in commands that fail on their system. **No Rust change, no new crate.**

## Diagram

```mermaid
flowchart TD
    K["Ctrl+R"] --> B["__bashpedia in bashpedia.bash"] --> U["list UI: search, Ctrl+S, fill placeholders"]
    U -->|"Enter / Tab"| I["READLINE_LINE set, cursor at end; nothing runs"]
    U -->|"Esc / Ctrl+C / Ctrl+G"| N["prompt unchanged"]
    S["bash selftest.sh [IMAGE | --host]"] --> T["read commands.tsv beside the script"]
    T -->|"default IMAGE = ID:VERSION_ID of /etc/os-release"| C["docker run -d IMAGE; apt-get install packages; docker network disconnect bridge"]
    C --> R["docker exec: selftest.sh --inside (refuses without /.dockerenv)"]
    R --> F["per command: fresh fixture copy, fill placeholders, timeout 10 bash -c"]
    F --> Q["OK / FAIL syntax rejected / SKIP environment / MISSING tool"]
    T -->|"--host"| H["per tool: command -v, version, help corpus; never runs a data command, never sudo"]
    H --> O["per command: every option must appear in its tool's help corpus"] --> Q2["OK / FAIL / SKIP no man page / MISSING"]
    Q & Q2 --> W["append each line to ~/bashpedia-selftest.txt at once; summary last; exit 1 if any FAIL"]
```

## Files

| File | Job | Max lines |
|---|---|---|
| `selftest.sh` (new, repo root) | Both modes: setup, fixtures, fill, run or option check, classify, report | 70 |
| `Dockerfile` | `dist` also copies `selftest.sh` and `data/commands.tsv` (5 files) | +1 |
| `tests/selftest.sh` (new) | Acceptance checks 1-9, run in CI only | 30 |
| `.github/workflows/build.yml` | Job `build`, after the dist artifact: `bash tests/selftest.sh` (`if: !cancelled()`) | +2 |
| `README.md` | How to run both modes and what each detects | +4 |
| `src/main.rs`, `data/commands.tsv`, `install.sh`, `bashpedia.bash`, `CLAUDE.md` | Unchanged (host mode runs no data command, so the CLAUDE.md rule holds) | 0 |

## Data format

`data/commands.tsv` (unchanged): tab-separated, no header; per tool one 2-column syntax row, then 10 (30 for git, ip, ufw, grep, htop, ps, apt, iperf3) rows of `tool`, `command`, `description`. E.g. `apt	sudo apt install PACKAGE	Install a package`. Placeholder = maximal run of `A-Z0-9_` starting `A-Z`, 2+ chars, not after `-`, not in `NR NF END HEAD MEM CPU PERCENT_MEM PERCENT_CPU`.

Report `~/bashpedia-selftest.txt`: overwritten at start; header; one tab-separated line `STATUS tool command detail` per non-OK result in data order (detail = first nonblank output line, max 200 chars); INFO version lines (host mode); summary last.
```
# bashpedia selftest 2026-12-15 10:00 mode=container image=ubuntu:18.04
FAIL	git	git switch -c BRANCH	git: 'switch' is not a git command. See 'git --help'.
SKIP	systemctl	systemctl status SERVICE	System has not been booted with systemd as init system (PID 1). Can't operate.
MISSING	iperf3	30 commands
# OK 371 FAIL 2 SKIP 7 MISSING 30 (total 410)
```

## Behavior of selftest.sh

**Start**: `bash selftest.sh` (container, image from os-release), `bash selftest.sh IMAGE`, `bash selftest.sh --host`. No prompts, stdin `/dev/null`, progress `n/410` on stderr. No docker, non-apt image or bad argument: one line suggesting `--host`, exit 2.
**Container**: `docker run -d --rm --name bashpedia-selftest-$$ -v "$DIR:/bp:ro" IMAGE sleep 7200` (no socket, no `--privileged`, no other mount; `sleep 7200` ends orphans). `trap 'docker rm -f ...' EXIT INT TERM`. `apt-get update`, then `DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends` **one package at a time** (a failure becomes MISSING): sudo procps htop gawk sed grep findutils tar xz-utils curl git openssh-client iproute2 net-tools iputils-ping iperf3 ufw docker-cli systemd. Then `docker network disconnect bridge`: tests run offline. Then `docker exec ... bash /bp/selftest.sh --inside`, whose stdout is appended to the report.
**Inside** (root, so `sudo` needs no password): fixtures built once in `/fx`, failures ignored: `f.txt` (`hello world`, `bye`), `f.txt...` (so `FILE...` resolves), `g.txt`, `pats`, `key`, `d/f.txt`, archives `a` (tar.gz), `a.tar.gz`, `a.tar`, `a.tar.xz`; `/fx` is a git repo with one commit on `main`. Per command: `rm -rf /w; cp -a /fx /w; cd /w; timeout -k 2 10 bash -c "$cmd" < /dev/null 2>&1`.
**Fixture map** (awk walks placeholder runs by the rule above, never plain replace; unknown name gives SKIP `no fixture for NAME`): ARCHIVE a, BRANCH bp, COMMAND true, COMMIT HEAD, CONTAINER bp, CONTAINER_PORT 80, DIR d, END_PATTERN bye, EXT txt, FILE f.txt, FILE1 f.txt, FILE2 g.txt, GATEWAY/HOST/IP/JUMP_HOST 127.0.0.1, HOST_PORT/PORT 8080, LOCAL_PORT 8081, REMOTE_PORT 8082, IFACE lo, IMAGE debian, KEY token, KEYWORD/OLD/PATTERN/PATTERN1/START_PATTERN/TEXT/WORD hello, NEW/PATTERN2 bye, KEY_FILE key, MAC 02:00:00:00:00:01, MESSAGE msg, NAME bp, NETWORK 10.98.0.0, NEW_PATH h.txt, NUMBER 1, OLD_PATH f.txt, PACKAGE hello, PATTERNS_FILE pats, PID/PID1/PID2 1, PROFILE OpenSSH, SERVICE ssh, TOKEN abc, TYPE ext4, URL http://127.0.0.1:9/, USER root, VALUE x, VERSION 1.0.
**Classify (container)**: tool not on PATH: one MISSING line per tool. Exit 0, exit 1 with no output (no match: grep, find, pgrep), or 124/137 (still running at timeout: htop, `ip monitor`, `-f`, `iperf3 -s`, `ssh -N`): OK. Output matches `unrecognized option|invalid option|unknown option|illegal option|unknown (shorthand )?flag|is not a (git|docker) command|[Uu]sage:`: FAIL. Anything else: SKIP (needs systemd, capabilities, network, a server or a daemon).
**Host**: never evaluates text from the data file, never calls sudo, writes only the report. Tools = first column of the 25 syntax rows. Once per tool: `command -v` (else MISSING with count); version (`-V` for ssh, ping, ip, else `--version`; first line as INFO); corpus = `TOOL --help` + `man TOOL` (+ `man apt-get` for apt). Git and docker add `git SUB -h` / `docker SUB --help`, SUB = second word if it matches `^[a-z-]+$`; "is not a ... command" gives FAIL. Every probe: `timeout 5`, stdin `/dev/null`, `PAGER=cat MANPAGER=cat SYSTEMD_PAGER= MANWIDTH=200`.
**Option check (host)**: drop `sudo`, quoted strings and `$(...)`; split on `|`, `&&`, `;`, `>`; check only segments starting with the row's tool. `--name[=x]` must match `--name([^[:alnum:]-]|$)`; `-xyz` passes if `-xyz` or each of `-x`, `-y`, `-z` matches `(^|[^[:alnum:]-])-x([^[:alnum:]]|$)`. Digit-only (`-1`, `-4`) and bare `-` are skipped. Unknown option: FAIL if the corpus had a man page, else SKIP `no man page; --help may omit options`. Nothing to check: OK.

## Decisions

- **Host mode = option check against help text, no execution**: safety is provable by reading 20 lines; rejected bwrap/unshare sandbox (docker.sock and D-Bus stay reachable through a read-only bind, userns blocked on Ubuntu 24.04, bwrap often absent) and a per-row safe flag (format change; one wrong flag runs a destructive command on the host).
- **Container mode runs all 410 for real with one generic fixture map**: one cheap path; rejected porting `tests/commands.sh` checks (needs systemd, sshd, a VM; 400+ lines).
- **FAIL only for syntax rejection, other failures SKIP**: answers "does this distro's tool accept the command"; rejected "nonzero exit = FAIL" (most fail for lack of systemd or network).
- **Offline after install, no socket, not privileged**: nothing reaches the host or LAN; rejected `--network none` from the start (cannot install) and a prebuilt image (registry upkeep).
- **Ship `commands.tsv` in dist**: zero Rust; rejected a `bashpedia --builtins` flag (code plus tests).
- **Missing man page downgrades FAIL to SKIP**: slim installs omit man pages and `apt --help` lists few options; rejected trusting `--help` alone (false FAILs).
- **Debian/Ubuntu images only; one script, two modes, one report; lines appended at once**: matches "Write for Debian", survives interruption; rejected per-distro package maps and writing at the end.

## Acceptance checks

All in `tests/selftest.sh` on the GitHub runner (has Docker; host mode on a runner is allowed). `W=$(mktemp -d)`, `HOME=$W`.
1. [dist] `ls dist` is exactly `bashpedia bashpedia.bash commands.tsv install.sh selftest.sh`; `cmp dist/commands.tsv data/commands.tsv`; `bash -n dist/selftest.sh`; `wc -l` at most 70.
2. [container] `bash dist/selftest.sh debian:13 < /dev/null` ends within 40 min with exit 0; line 1 has `mode=container image=debian:13`; last line `# OK a FAIL 0 SKIP c MISSING 0 (total 410)` with a+c=410; every other line has 4 tab fields and status FAIL, SKIP or MISSING.
3. [container] On debian:13 none of `htop`, `ip monitor`, `sudo journalctl -u SERVICE -f`, `iperf3 -s`, `ssh -N -D 1080 USER@HOST` is FAIL, and at most 8 of the 70 find, grep, tar, chmod, du rows are SKIP (fixtures work).
4. [planted] Copy dist to `$W/p`, append rows `ps	ps --bogus-opt	x` and `git	git frobnicate	x`: on debian:13 both are FAIL, total 412, exit 1.
5. [old distro] `ubuntu:18.04` (git 2.17): `git switch -c BRANCH` and `git restore FILE` are FAIL with `is not a git command`.
6. [isolation] During check 2, `docker inspect bashpedia-selftest-*` shows `Privileged=false`, one mount `/bp` with `RW=false`, no networks after install. `bash dist/selftest.sh --inside` on the runner prints `Refusing: not inside a container`, exit 2.
7. [host safety] In `docker run --rm bashpedia`: a stub dir first on PATH wraps every tool except grep, awk, sed, plus sudo; each stub logs its args and execs the real binary only for `--help`, `--version`, `-V`, `git SUB -h`, `docker SUB --help`, else logs VIOLATION and exits 1. After `touch /tmp/m; bash /opt/bashpedia/selftest.sh --host < /dev/null`: no VIOLATION, no sudo call, and `find / -xdev -newer /tmp/m -type f` (outside /proc, /tmp, /var/cache) lists only the report.
8. [host detection] Same image: line 1 has `mode=host`; one INFO line per installed tool; total 410; `rm /usr/bin/iperf3` then rerun gives `MISSING	iperf3	30 commands`. On the runner (has man pages) the planted rows of check 4 are FAIL.
9. [unattended] `timeout 120 bash dist/selftest.sh debian:13` killed mid-run leaves a report starting with the header line, and `docker ps -aq --filter name=bashpedia-selftest` is empty.
