# Acceptance checks for selftest.sh (docs/ARCHITECTURE.md). CI only: needs Docker, runs host mode on the runner. Run after dist/ is built.
[ "$CI" = true ] || { echo 'Refusing to run outside CI'; exit 1; }
FAILED=0; W=$(mktemp -d); R=$W/bashpedia-selftest.txt; export HOME=$W; T=$'\t'
ok() { if eval "$2"; then echo "ok: $1"; else FAILED=1; echo "::error::$1 | $2"; grep -v ^SKIP "$R" | head -c 3000; fi; }
plant() { mkdir -p $W/p; cp dist/* $W/p; printf "$1" > $W/p/commands.tsv; bash $W/p/selftest.sh "$2" < /dev/null 2> /dev/null; rc=$?; }
ok 'dist has 5 files' '[ "$(ls dist | tr "\n" " ")" = "bashpedia bashpedia.bash commands.tsv install.sh selftest.sh " ] && cmp dist/commands.tsv data/commands.tsv'
ok '--inside refuses outside a container' '[ "$(bash dist/selftest.sh --inside)" = "Refusing: not inside a container" ]'

spy() { for i in $(seq 400); do c=$(docker ps -q --filter name=bashpedia-selftest); [ -n "$c" ] && docker top $c | grep -q -- --inside &&
  { docker inspect -f '{{.HostConfig.Privileged}} {{range .Mounts}}{{.Destination}}:{{.RW}} {{end}}{{len .NetworkSettings.Networks}}' $c; return; }; sleep 3; done; }
spy > $W/inspect & timeout 2400 bash dist/selftest.sh debian:13 < /dev/null 2> /dev/null; rc=$?; cp $R $W/debian.txt; wait
ok 'debian:13: no FAIL, nothing missing' '[ $rc = 0 ] && head -1 $R | grep -q "mode=container image=debian:13" && tail -1 $R | grep -qE "^# OK [0-9]+ FAIL 0 SKIP [0-9]+ MISSING 0 \(total 410\)$"'
ok 'result lines have 4 fields' 'sed "1d;\$d" $R | awk -F"\t" "NF != 4 || \$1 !~ /^(FAIL|SKIP|MISSING)\$/ { exit 1 }"'
ok 'fixtures work' '[ "$(grep -cP "^SKIP\t(find|grep|tar|chmod|du)\t" $R)" -le 8 ]'
ok 'container is unprivileged, read-only, offline' 'grep -qx "false /bp:false 0" $W/inspect'
plant "ps${T}ps [OPTION]...\nps${T}ps --bogus-opt${T}x\ngit${T}git [OPTION]...\ngit${T}git frobnicate${T}x\n" debian:13
ok 'bad commands FAIL in a container' '[ $rc = 1 ] && [ "$(grep -c ^FAIL $R)" = 2 ] && tail -1 $R | grep -q "(total 2)"'
plant "git${T}git [OPTION]...\ngit${T}git status${T}x\ngit${T}git switch -c BRANCH${T}x\ngit${T}git restore FILE${T}x\n" ubuntu:18.04
ok 'ubuntu:18.04 git rejects switch and restore' '[ "$(grep -c "^FAIL.*is not a git command" $R)" = 2 ] && tail -1 $R | grep -q "^# OK 1 FAIL 2"'
timeout 90 bash dist/selftest.sh debian:13 < /dev/null 2> /dev/null; sleep 2
ok 'a killed run leaves a report and no container' 'head -1 $R | grep -q "^# bashpedia selftest" && tail -1 $R | grep -q "^# STOPPED" && [ -z "$(docker ps -aq --filter name=bashpedia-selftest)" ]'

mkdir $W/stub; for t in $(cut -f1 data/commands.tsv | sort -u | grep -vxE "grep|awk|sed") sudo; do r=$(command -v $t) || continue # stubs that log anything but help and version
  printf '#!/bin/bash\ncase "$#:$*" in 1:--help|1:--version|1:-V|2:*" -h"|2:*" --help") exec %s "$@";; esac\necho "VIOLATION %s $*" >> %s; exit 1\n' "$r" "$t" $W/violations > $W/stub/$t; chmod +x $W/stub/$t; done
touch $W/m; PATH=$W/stub:$PATH bash dist/selftest.sh --host < /dev/null > /dev/null
ok 'host mode runs only help, version and man' '[ ! -e $W/violations ] && head -1 $R | grep -q mode=host && tail -1 $R | grep -q "(total 410)$"'
ok 'host mode writes only the report' '[ -z "$(find / -xdev -newer $W/m -type f -not -path "/proc/*" -not -path "/tmp/*" -not -path "/var/*" -not -path "/run/*" -not -path "/home/runner/*" 2> /dev/null)" ]'
plant "ps${T}ps [OPTION]...\nps${T}ps --bogus-opt${T}x\ngit${T}git [OPTION]...\ngit${T}git frobnicate${T}x\n" --host
ok 'bad commands FAIL on the host' '[ $rc = 1 ] && [ "$(grep -c ^FAIL $R)" = 2 ]'
[ $FAILED = 0 ] && echo 'ALL OK: selftest'; exit $FAILED
