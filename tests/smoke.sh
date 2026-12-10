# Basics. Run: cat tests/ui.sh tests/smoke.sh | docker run --rm -i bashpedia bash -e
sh /opt/bashpedia/install.sh # second install: the image already ran it once
check '[ "$(grep -c bashpedia.bash ~/.bashrc)" = 1 ]'
open bash
keys 'echo my deploy' Enter; keys C-r; keys C-s; sees 'Saved'; sees '+ echo my deploy'
check '[ "$(stat -c %a ~/.local/share/bashpedia/bookmarks.tsv)" = 600 ]'
keys Escape; keys 'history -c; clear' Enter; keys C-r; keys 'deploy'; sees '+ echo my deploy'
keys C-s; sees 'Removed'; keys C-u; keys 'grep'; sees 'Syntax: grep'; keys C-s; sees 'Cannot save'
keys C-u; keys 'ps memory'; sees '* ps aux'; keys Enter; sees '# ps aux'
check '! tmux capture-pane -pt t | grep -qF PID' # inserted, not run
echo 'ALL OK: smoke'
