# Unusual bookmark files. Run: cat tests/ui.sh tests/bookmarks.sh | docker run --rm -i bashpedia bash -e
F=~/.local/share/bashpedia/bookmarks.tsv; mkdir -p "${F%/*}"

printf 'make test\tRun the tests\r\n\n\nsudo make install\nfoo bar' > "$F" # CRLF, blank lines, no final newline
open bash; keys 'make' Enter; keys clear Enter; keys C-r; keys 'make'
check 'tmux capture-pane -pt t | sed -n 2,3p | grep -c "^+ .*make" | grep -qx 2' # saved beat history
sees '# Run the tests'; keys C-u; keys 'foo bar'; keys C-s; sees 'Removed'; keys Escape
keys 'echo brand new' Enter; keys C-r; keys C-s; sees 'Saved'; keys Escape
check 'grep -q "^make test" $F && grep -q "^sudo make install" $F && grep -q "^echo brand new" $F && ! grep -q foo $F'

keys 'stty -a > /tmp/1' Enter; keys C-r; keys C-s; keys Escape; keys 'stty -a > /tmp/2' Enter; check 'cmp /tmp/1 /tmp/2'
keys 'echo "one' Enter; keys 'two"' Enter; keys 'cat <<X' Enter; keys 'hi' Enter; keys 'X' Enter; keys C-r; keys 'cat <<X'
keys C-s; sees 'Cannot save'; keys Escape
keys clear Enter; keys C-r; tmux resize-window -t t -x 5 -y 1; sleep 1; keys Down; tmux resize-window -t t -x 100 -y 12; sleep 1
keys C-u; keys grep; sees 'Syntax: grep'; keys Escape

S=u; open bash; S=t; keys 'echo from-t' Enter; S=u; keys 'echo from-u' Enter # two searches open at once
S=t; keys C-r; keys from-t; S=u; keys C-r; keys from-u; S=t; keys C-s; sees Saved; S=u; keys C-s; sees Saved; keys Escape; S=t; keys Escape
check 'grep -q from-t $F && grep -q from-u $F'

printf 'caf\351 x\nkeepme now\n' > "$F"; cp "$F" /tmp/before # not valid UTF-8: load it, never rewrite it
keys 'echo unsaved' Enter; keys C-r; keys C-s; sees 'Cannot save'; keys C-u; keys keepme; sees '+ keepme now'; keys Escape
check 'cmp $F /tmp/before'

keys 'export XDG_DATA_HOME=/tmp/xdg' Enter; keys 'echo xdg' Enter; keys C-r; keys C-s; sees Saved; keys Escape
check 'grep -q "echo xdg" /tmp/xdg/bashpedia/bookmarks.tsv'

useradd -m u; cd /; export HOME=/home/u; G=$HOME/.local/share/bashpedia/bookmarks.tsv
runuser -u u -- sh /opt/bashpedia/install.sh; runuser -u u -- sh -c "mkdir -p ${G%/*}; echo 'keep me' > $G; chmod 444 $G"
S=ro; open 'runuser -u u -- env HOME=/home/u bash'; keys 'echo denied' Enter; keys C-r; keys C-s; sees 'Cannot save: Permission denied'
check '[ "$(cat $G)" = "keep me" ]'
echo 'ALL OK: bookmarks'
