# Stage 4: own history log, import, Ctrl+D, export. Run: cat tests/ui.sh tests/history.sh | docker run --rm -i bashpedia bash -e
useradd -m h; printf 'echo old1\necho old2\n' > /home/h/.bash_history; chown h /home/h/.bash_history
runuser -u h -- sh /opt/bashpedia/install.sh > /dev/null
L=/home/h/.local/share/bashpedia/history.tsv; H='runuser -u h -- env HOME=/home/h bash'
tmux new -d -s a -x 100 -y 12 "$H"; tmux new -d -s b -x 100 -y 12 "$H"; sleep 3 # two shells import at once
check "[ \$(grep -c 'echo old1' $L) = 1 ] && [ \$(stat -c %a $L) = 600 ] && [ \$(ls ${L%/*} | wc -l) = 1 ]"

S=a; keys 'echo from-a' Enter; S=b; keys 'echo from-b' Enter
S=a; keys C-r; check '[ "$(row 2)" = "  echo from-b" ]'; keys Escape # every terminal, newest first
check "! tail -2 $L | cut -f1 | grep -qx 0"

keys ' echo secret' Enter; keys 'HISTIGNORE=pwd' Enter; keys pwd Enter; keys Enter # what bash skips, we skip
check "! grep -q secret $L && ! cut -f2 $L | grep -qx pwd"
for S in a b; do keys "PROMPT_COMMAND+=\$'\\n''history -a; history -n'" Enter; done
S=b; keys 'echo b-only' Enter; S=a; keys Enter; keys Enter # empty Enter after loading b's history logs nothing
check "[ \$(grep -c b-only $L) = 1 ]"
keys 'echo "one' Enter; keys 'two"' Enter; check "[ \$(grep -cF 'echo \"one\\ntwo\"' $L) = 1 ]"
keys C-r; keys two; check '[ "$(row 2)" = "  echo \"one two\"" ]'; keys Enter; sees 'two"' # both lines back, not run
check "[ \$(grep -c one $L) = 1 ]"; keys C-u

touch /home/h/bashpedia-export.txt
keys C-r; keys from; keys C-o; sees 'Exported 2 to ~/bashpedia-export-2.txt'; keys Escape
check "[ \$(stat -c %a /home/h/bashpedia-export-2.txt) = 600 ] && [ ! -s /home/h/bashpedia-export.txt ]"
keys 'bashpedia --export from- > /tmp/f' Enter; check '[ "$(cat /tmp/f)" = "$(printf "echo from-a\necho from-b")" ]'
keys 'set -o noclobber; bashpedia --export > /tmp/f; set +o noclobber' Enter; sees 'cannot overwrite'

S=e; open bash # set -eu, an array PROMPT_COMMAND, sourced twice
keys "set -eu; PROMPT_COMMAND=('echo st=\$?'); . ~/.local/lib/bashpedia/bashpedia.bash; . ~/.local/lib/bashpedia/bashpedia.bash" Enter
keys '! true' Enter; sees 'st=1'; keys C-r; keys zzz; sees '> zzz'; keys Escape
keys 'echo "${PROMPT_COMMAND[*]}" | grep -c __bashpedia_log > /tmp/n; echo ali""ve' Enter; sees alive; check '[ "$(cat /tmp/n)" = 1 ]'

S=t; open bash; R=/root/.local/share/bashpedia/history.tsv
keys 'echo deleteme' Enter; keys 'echo keepme' Enter
keys C-r; keys deleteme; keys C-d; sees 'Press Ctrl+D again'; check "grep -q deleteme $R"
keys C-d; sees 'Deleted 1'; check '[ -z "$(row 2)" ]'
check "! grep -q deleteme $R && grep -q keepme $R && [ \$(stat -c %a $R) = 600 ] && [ \$(ls ${R%/*} | wc -l) = 1 ]"
keys C-u; keys keepme; keys C-d; keys Down; keys C-d; keys Escape; check "grep -q keepme $R" # another key disarms
keys C-r; keys 'grep -rn'; keys C-d; keys C-d; sees 'Cannot delete: it is built in'; keys Escape

keys 'echo from-t' Enter; keys 'history -c; clear' Enter; keys C-r; keys from-t; check '[ "$(row 2)" = "  echo from-t" ]'; keys Escape
keys -- --export; keys C-r; sees '> --export'; keys Escape; keys C-u
keys "rm $R" Enter; keys 'echo gone' Enter; check "[ ! -e $R ]" # not recreated; Ctrl+R falls back to bash's history
keys C-r; check '[ "$(row 2)" = "  echo gone" ]'; keys Escape
mkdir -p /tmp/xdg/bashpedia; touch /tmp/xdg/bashpedia/history.tsv
keys 'export XDG_DATA_HOME=/tmp/xdg' Enter; keys 'echo xdg' Enter; check 'grep -q "echo xdg" /tmp/xdg/bashpedia/history.tsv'; keys C-r; keys xdg; check '[ "$(row 2)" = "  echo xdg" ]'; keys Escape
echo 'PROMPT_COMMAND=; . ~/.local/lib/bashpedia/bashpedia.bash; PROMPT_COMMAND="$PROMPT_COMMAND; echo pc-ok"' > /tmp/rc
S=c; open 'bash --rcfile /tmp/rc'
keys 'echo hi' Enter; check '[ $(tmux capture-pane -pt c | grep -c pc-ok) -ge 2 ]' # a later "$PROMPT_COMMAND; ..." still runs

mkdir -p /tmp/big/bashpedia; seq 100000 | sed 's/^/0\techo n/' > /tmp/big/bashpedia/history.tsv
S=p; open 'env XDG_DATA_HOME=/tmp/big bash'
keys 'TIMEFORMAT=%R; { time for i in {1..100}; do __bashpedia_log; done; } 2> /tmp/time' Enter
check 'awk "{ exit !(\$1 < 2) }" /tmp/time'
keys C-r; keys n99999; check '[ "$(row 2)" = "  echo n99999" ]'; keys Escape
check 'timeout 1 ~/.local/lib/bashpedia/bashpedia --export > /dev/null < <(sleep 5)' # never reads stdin
echo 'ALL OK: history'
