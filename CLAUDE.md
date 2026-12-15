# Bashpedia

A Rust CLI that replaces bash `Ctrl+R`: fuzzy-search bookmarked Linux commands plus shell history, and look up syntax and examples.

## Commands

No Rust on the host; everything runs in Docker.

- Build and test: `docker build -t bashpedia .`
- Try it: `docker run --rm -it bashpedia`, then press `Ctrl+R`
- Test on GitHub: every push runs `tests/` (see `.github/workflows/build.yml`)
- Build natively on Ubuntu: the `bash ubuntu` block in `README.md` (CI job `native` runs it)
- Package for Linux: `docker build --target dist --output dist .`, copy `dist/` over, run `sh install.sh`

## Rules

- Keep code minimal: prefer deleting lines to adding them, and justify every new crate.
- Commands are data, not code: they live in `data/commands.tsv`, 10 per tool, 30 for git, ip, ufw, grep, htop, ps, apt and iperf3.
- Selecting a command only inserts it on the prompt. Never execute it.
- Run commands from the data file only inside a throwaway container or a GitHub runner, never on the host.

## Multi-agent workflow

The main session is the developer and the only one that edits code. It delegates to:

| Agent | When | Returns |
|---|---|---|
| `architect` | Before a new feature or structural change | `docs/ARCHITECTURE.md` |
| `tester` | In the background, after every change to `data/` or `src/` | PASS/FAIL report |
| `reviewer` | After a feature lands, before the next one starts | CUT/KEEP list of lines to remove |

1. **Design**: ask `architect`. Skip for small fixes.
2. **Build**: implement the design.
3. **Test**: start `tester` in the background, one per area (e.g. data and UI) so they run concurrently.
4. **Fix**: reproduce each FAIL, fix it, and send the same `tester` back to retest.
5. **Stop** when the report says PASS, or after 3 rounds. Then report what still fails.
6. **Trim**: ask `reviewer`, apply the CUTs you agree with, and rerun the tests. Revert any cut that breaks one.
