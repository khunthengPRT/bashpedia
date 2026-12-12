#!/bin/sh
# Installs Bashpedia for the current user. Run again to upgrade.
set -eu
cd "$(dirname "$0")"
dir=$HOME/.local/lib/bashpedia
mkdir -p "$dir"
bin=bashpedia; [ -f "$bin" ] || bin=target/release/bashpedia # dist/ or a cargo build in the repo
install -m 755 "$bin" "$dir/bashpedia"
install -m 644 bashpedia.bash "$dir/"
line='source ~/.local/lib/bashpedia/bashpedia.bash'
grep -qxF "$line" ~/.bashrc 2>/dev/null || printf '\n%s\n' "$line" >> ~/.bashrc
echo 'Installed. Open a new terminal and press Ctrl+R.'
