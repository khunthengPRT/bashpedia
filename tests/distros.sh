# Installs dist/ on old and new Linux releases. Run on Linux: cat tests/ui.sh tests/distros.sh | bash -e
ls -ld dist; chmod 755 dist; chmod 644 dist/* # Windows drops the executable bit
for image in ubuntu:18.04 ubuntu:24.04 debian:10 debian:13; do
  echo "== $image"; S=${image//[:.]/-}; id=$(docker run -d --rm -v "$PWD/dist:/dist:ro" "$image" sleep 900)
  docker exec "$id" useradd -m u; in_it="docker exec -u u -w / -e HOME=/home/u -e LANG=C.UTF-8 -e TERM=xterm $id"
  $in_it sh -c 'rm ~/.bashrc; sh /dist/install.sh' < /dev/null; check "$in_it grep -q bashpedia.bash /home/u/.bashrc" # no .bashrc
  $in_it sh -c 'printf "alias x=y" > ~/.bashrc; sh /dist/install.sh; sh /dist/install.sh' < /dev/null # no final newline, twice
  check "[ \"\$($in_it grep -c . /home/u/.bashrc)\" = 2 ]"; check "[ -z \"\$($in_it bash -c '. ~/.bashrc' 2>&1)\" ]"
  open "${in_it/exec/exec -it} bash"
  keys C-r; keys 'grep'; sees '* grep -rn'; sees 'Syntax: grep'; keys Enter; sees 'Fill PATTERN (1/2)'; keys Enter; keys Enter; sees "$ grep -rn 'PATTERN' DIR"; keys C-u
  keys 'bind -X' Enter; sees 'C-r": "__bashpedia'; keys clear Enter
  keys 'echo "a\b&c'; keys C-v Tab; keys 'd" >> /tmp/o' Enter; keys C-r; keys Enter; keys Enter # logged, then inserted back
  want=$(printf '%s\t%s' 'echo "a\\b&c' 'd" >> /tmp/o'); got=$($in_it sh -c 'grep -F "&c" ~/.local/share/bashpedia/history.tsv | head -1 | cut -f2-')
  check '[ "$got" = "$want" ] && [ "$($in_it cat /tmp/o | wc -l)" = 2 ] && [ "$($in_it sort -u /tmp/o | wc -l)" = 1 ]'
  keys 'echo keep' Enter; keys C-r; keys C-s; sees 'Saved'; keys Escape; keys 'set -o vi' Enter; keys C-r; sees '+ echo keep'
  docker rm -f "$id" > /dev/null
done
echo 'ALL OK: distros'
