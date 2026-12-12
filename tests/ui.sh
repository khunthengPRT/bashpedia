# Helpers that drive a terminal in tmux. Put before another test script; S picks the tmux session.
S=t
open() { tmux new -d -s "$S" -x 100 -y 12 "$@"; sleep 2; }
keys() { tmux send-keys -t "$S" "$@"; sleep 1; }
fail() { echo "::error::$1 | screen: $(tmux capture-pane -pt "$S" | head -4 | tr '\n' '~')"; exit 1; }
sees() { tmux capture-pane -pt "$S" | grep -qF -- "$1" || fail "expected '$1'"; echo "ok: $1"; }
check() { eval "$1" || fail "check failed: $1"; echo "ok: $1"; }
row() { tmux capture-pane -pt "$S" | sed -n "$1p" | sed 's/ *$//'; }
styled() { tmux capture-pane -ept "$S" | sed -n "$1p" | grep -qE $'\e\\[([0-9]+;)*'"$2"'[;m]'; } # row has SGR code $2 (4 underline, 7 reverse)
