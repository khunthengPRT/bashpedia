# Sourced from ~/.bashrc by install.sh. Before that line you may set BASHPEDIA_KEY (default \C-r) or BASHPEDIA_HISTORY=0.
[[ $- == *i* ]] || return 0
bashpedia() { XDG_DATA_HOME=${XDG_DATA_HOME-} "${BASH_SOURCE[0]%/*}/bashpedia" "$@"; } # beside this file; same folder as the hook even if XDG is not exported
__bashpedia_file() { __bashpedia_f=${XDG_DATA_HOME:-$HOME/.local/share}/bashpedia/history.tsv; } # on every call: XDG may change
__bashpedia() {
  local cmd src=history; __bashpedia_file
  # Our log only while this shell writes to it; otherwise bash's own history, as before
  [[ ${PROMPT_COMMAND[*]-} == *__bashpedia_log* && ${PS0-} == *__bashpedia_ran* && -o history && -f $__bashpedia_f ]] && src=:
  cmd=$(HISTTIMEFORMAT= $src | bashpedia -- "$READLINE_LINE") || return 0 # not 1: it would exit a `set -e` shell
  READLINE_LINE=$cmd READLINE_POINT=999999999 # bash clamps this to the end of the line
}
__bashpedia_log() { # appends the command that just ran, as bash recorded it, so whatever bash ignores is skipped too
  local s=$? h c b='\' re='^ *[0-9]+[ *] (.*)'
  __bashpedia_file; h=$(HISTTIMEFORMAT= history 1)
  if [[ -z ${__bashpedia_last+x} ]]; then # first prompt: import ~/.bash_history once
    [[ -e $__bashpedia_f ]] || (HISTSIZE=-1; history -c; history -r; HISTTIMEFORMAT= history) | bashpedia --import
  elif [[ ${__bashpedia_ran+x} && $h != "$__bashpedia_last" && -f $__bashpedia_f && $h =~ $re ]]; then
    c=${BASH_REMATCH[1]//"$b"/"$b$b"}; c=${c//$'\n'/"$b"n} # quoted, so bash 4.4 to 5.2 escape alike
    printf '%(%s)T\t%s\n' -1 "$c" >> "$__bashpedia_f"
  fi
  __bashpedia_last=$h; unset __bashpedia_ran; return $s # keeps $? for the rest of PROMPT_COMMAND
}
if [[ ${BASHPEDIA_HISTORY-} != 0 && ${PROMPT_COMMAND[*]-} != *__bashpedia_log* ]] && (( BASH_VERSINFO[0] * 100 + BASH_VERSINFO[1] >= 404 )); then # PS0: bash 4.4
  __bashpedia_nl=$'\n'; PROMPT_COMMAND[0]="__bashpedia_log && :${PROMPT_COMMAND[0]:+$__bashpedia_nl${PROMPT_COMMAND[0]}}" # first, to see $?; "&& :" stops `set -e` exiting
  PS0+='${__bashpedia_ran:=}' # expands to nothing, and marks that a command ran (an empty Enter does not)
fi
__bashpedia_key=${BASHPEDIA_KEY:-\\C-r}
[[ $__bashpedia_key == '\C-'* || $__bashpedia_key == '\e'* ]] ||
  { echo 'bashpedia: BASHPEDIA_KEY must start with \C- or \e; using \C-r' >&2; __bashpedia_key='\C-r'; }
for __map in emacs vi-insert vi-command; do bind -m "$__map" -x "\"$__bashpedia_key\": __bashpedia"; done
unset __map __bashpedia_key __bashpedia_nl
