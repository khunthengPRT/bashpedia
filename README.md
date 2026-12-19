# Bashpedia

Ctrl+R for bash: fuzzy-search your history from every terminal, your saved commands, and a built-in dictionary of 420 common Linux commands with their syntax. Selecting a command puts it on the prompt; it never runs it.

## Build on Ubuntu

From a clone of this repository. Ubuntu's own `cargo` is too old (Bashpedia needs Rust 1.88), so this uses rustup:

```bash ubuntu
sudo apt-get update && sudo apt-get install -y build-essential curl git
curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --profile minimal
. "$HOME/.cargo/env"
cargo test --locked
cargo build --release --locked
sh install.sh
```

Then open a new terminal and press Ctrl+R. Run `sh install.sh` again after a rebuild to upgrade.

## Build with Docker

```bash
docker build -t bashpedia .                          # builds and runs the unit tests
docker run --rm -it bashpedia                        # try it, then press Ctrl+R
docker build --target dist --output dist . && sh dist/install.sh   # install the static binary
```

## Self-test

Which built-in commands fail on your system? Start one of these, walk away, then read `~/bashpedia-selftest.txt` (one `FAIL`, `SKIP` or `MISSING` line per problem, a summary last):

```bash
bash dist/selftest.sh            # runs all 420 in a throwaway, offline Docker container of your distro (or: ubuntu:22.04, debian:12...)
bash dist/selftest.sh --host     # changes nothing: checks each tool and option against its --help and man page
```

`FAIL` means the tool rejected the command (an option or subcommand your version lacks); `SKIP` means it could not be judged there (it needs systemd, root, a network or a man page).

## Keys

| Key | Does |
|---|---|
| type | search; every word must match |
| Up/Down, Ctrl+P/N, Ctrl+R | move |
| Enter, Tab | put the command on the prompt (built-ins ask for each `PLACEHOLDER` first) |
| Ctrl+S | save the command to your bookmarks, or remove it |
| Ctrl+D twice | delete the command from Bashpedia's history |
| Ctrl+O | write the listed commands to `~/bashpedia-export.txt` (or `-2`, `-3`... never overwrites) |
| Esc, Ctrl+C | cancel |

`bashpedia --export [QUERY] > FILE` prints the same list reversed, like `history`: newest (or best match) last. In scripts and cron use `~/.local/lib/bashpedia/bashpedia --export`.

## Settings

Put these in `~/.bashrc` **before** the `source ~/.local/lib/bashpedia/bashpedia.bash` line.

- `BASHPEDIA_KEY='\C-xb'` opens Bashpedia with Ctrl+X B and leaves bash's own Ctrl+R alone. The value must start with `\C-` or `\e`.
- Keeping Bashpedia on Ctrl+R but still want bash's search? `bind '"\C-x\C-s": reverse-search-history'`
- `BASHPEDIA_HISTORY=0` turns off Bashpedia's own history; Ctrl+R then lists this terminal's bash history (or the existing log, if that is empty). Logging needs bash 4.4 or newer; older bash works as this setting does.

## Privacy

Bashpedia keeps every command bash records, with its time, in `$XDG_DATA_HOME/bashpedia/history.tsv` (default `~/.local/share/bashpedia/history.tsv`, mode 600), also after bash forgets it, and even if you turned off bash's history file: use `BASHPEDIA_HISTORY=0` for that. Commands that bash skips (a leading space with `HISTCONTROL=ignorespace`, `HISTIGNORE`) are skipped too. Ctrl+D deletes from that file only, not from `~/.bash_history`; deleting the whole file makes the next terminal import `~/.bash_history` again.
