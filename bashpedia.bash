# Sourced from ~/.bashrc by install.sh
[[ $- == *i* ]] || return 0
bashpedia() { "${BASH_SOURCE[0]%/*}/bashpedia" "$@"; } # the program sits beside this file
__bashpedia() {
  local cmd
  cmd=$(HISTTIMEFORMAT= history | bashpedia "$READLINE_LINE") || return 0 # not 1: it would exit a `set -e` shell
  READLINE_LINE=$cmd READLINE_POINT=999999999 # bash clamps this to the end of the line
}
for __map in emacs vi-insert vi-command; do bind -m "$__map" -x '"\C-r": __bashpedia'; done
unset __map
