# Drives the real program in tmux. Run: docker run --rm -i bashpedia bash -e < tests/smoke.sh
keys() { tmux send-keys -t t "$@"; sleep 1; }
sees() { tmux capture-pane -pt t | grep -qF -- "$1" || { echo "FAIL: expected '$1' in:"; tmux capture-pane -pt t; exit 1; }; echo "ok: $1"; }

sh /opt/bashpedia/install.sh # second install: the image already ran it once
[ "$(grep -c bashpedia.bash ~/.bashrc)" = 1 ]
tmux new -d -s t -x 100 -y 12 bash; sleep 1

keys 'echo my deploy' Enter; keys C-r; keys C-s; sees 'Saved'; sees '+ echo my deploy'
[ "$(stat -c %a ~/.local/share/bashpedia/bookmarks.tsv)" = 600 ]
keys Escape; keys 'history -c; clear' Enter; keys C-r; keys 'deploy'; sees '+ echo my deploy'
keys C-s; sees 'Removed'; keys C-u; keys 'grep'; sees 'Syntax: grep'; keys C-s; sees 'Cannot save'
keys C-u; keys 'ps memory'; sees '* ps aux'; keys Enter; sees '# ps aux'
! tmux capture-pane -pt t | grep -qF 'PID' # inserted, not run
