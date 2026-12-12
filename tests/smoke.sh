# Basics. Run: cat tests/ui.sh tests/smoke.sh | docker run --rm -i bashpedia bash -e
open bash
keys 'echo my deploy' Enter; keys C-r; keys C-s; sees 'Saved'; sees '+ echo my deploy'
check '[ "$(stat -c %a ~/.local/share/bashpedia/bookmarks.tsv)" = 600 ]'
keys Escape; keys 'history -c; clear' Enter; keys C-r; keys 'deploy'; sees '+ echo my deploy'
keys C-s; sees 'Removed'; keys C-u; keys 'grep'; sees 'Syntax: grep'; keys C-s; sees 'Cannot save'
keys C-u; keys 'ps memory'; sees '* ps aux'; keys Enter; sees '# ps aux'
check '! tmux capture-pane -pt t | grep -qF PID' # inserted, not run
S=k; open "env 'BASHPEDIA_KEY=\\C-xb' bash" # another key leaves bash's own Ctrl+R alone
keys C-x b; keys zzz; sees '> zzz'; keys Escape; keys C-u; keys C-r; sees '(reverse-i-search)'; keys C-g
S=x; open 'env BASHPEDIA_KEY=x bash'; sees 'BASHPEDIA_KEY must start'; keys 'echo xx'; sees 'echo xx'; keys C-u
keys C-r; keys zzz; sees '> zzz'; keys Escape
echo 'ALL OK: smoke'
