# Stage 3: highlight, ranking by use, filling placeholders. Run: cat tests/ui.sh tests/search.sh | docker run --rm -i bashpedia bash -e
open bash
for i in 1 2 3; do keys 'echo xbeta' Enter; done; keys 'echo beta' Enter; keys 'df -hl' Enter; keys 'df -hl' Enter; keys clear Enter
keys C-r; check 'styled 2 7 && ! styled 2 4' # empty query: newest first, nothing underlined
check '[ "$(row 2)" = "  clear" ]'
keys beta; check '[ "$(row 2)" = "  echo beta" ]' # exact word beats a command run more often
keys C-u; keys xbe; check '[ "$(row 2)" = "  echo xbeta" ]'
keys C-u; keys df; check 'row 2 | grep -q "^\* df -hl "' # among equal matches, the one you ran wins
keys C-u; keys dkr; check 'styled 2 4 && styled 2 7'
keys Escape

keys "echo $(printf 'Ä%.0s' $(seq 60))" Enter; keys clear Enter; tmux resize-window -t t -x 20 -y 6; sleep 1
keys C-r; keys ä; check '[ "$(row 2)" = "  echo ÄÄÄÄÄÄÄÄÄÄÄÄÄ" ]'; check '! row 3 | grep -q Ä'
keys Escape; tmux resize-window -t t -x 100 -y 12; sleep 1; keys clear Enter

keys C-r; keys 'ssh -J'; keys Enter; sees 'USER>'; sees 'Fill USER (1/3)'
keys bob; keys Enter; sees 'JUMP_HOST>'; keys gw; keys Escape; sees 'USER> bob'
keys Enter; keys Enter; keys Enter; sees '# ssh -J bob@gw bob@HOST'; keys C-u; keys clear Enter

keys C-r; keys 'chmod +x'; keys Enter; sees 'Fill FILE (1/1)'; keys 'my file'; keys Enter; sees '# chmod +x my file'; keys C-u
keys C-r; keys 'END {print NR}'; keys Enter; sees 'Fill FILE (1/1)'; keys Escape; sees '> END {print NR}'; keys Escape
keys clear Enter; keys C-r; keys 'HEAD~1'; keys Enter; sees '# git reset --soft HEAD~1'; keys C-u
keys C-r; keys 'top -o %MEM'; keys Enter; sees '# top -o %MEM'; keys C-u
keys 'echo HELLO WORLD' Enter; keys clear Enter; keys C-r; keys hello; keys Enter; sees '# echo HELLO WORLD'; keys C-u

keys clear Enter; keys 'ls -l'; keys C-r; keys C-u; keys 'chmod +x'; keys Enter; keys C-c; sees '# ls -l'
check '! tmux capture-pane -pt t | grep -q chmod'; keys C-u
keys 'stty -a > /tmp/1' Enter; keys C-r; keys 'chmod 600'; keys Enter; keys f; keys Enter; keys C-u; keys 'stty -a > /tmp/2' Enter
check 'cmp /tmp/1 /tmp/2'
echo 'ALL OK: search'
