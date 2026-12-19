#!/bin/bash
# Which built-in commands fail on this system? Report: ~/bashpedia-selftest.txt
#   bash selftest.sh [IMAGE]   run all of them in a throwaway, offline Docker container (default: this distro)
#   bash selftest.sh --host    change nothing: check tools and options against --help and man pages only
DIR=$(cd "$(dirname "$0")" && pwd); TSV=$DIR/commands.tsv; [ -f "$TSV" ] || TSV=$DIR/data/commands.tsv
REPORT=$HOME/bashpedia-selftest.txt; TAB=$'\t'; FAILRE='unrecognized option|invalid option|unknown option|illegal option|unknown (shorthand )?flag|is not a (git|docker) command|[Uu]sage:'
declare -A FX=([ARCHIVE]=a [BRANCH]=bp [COMMAND]=true [COMMAND1]=true [COMMAND2]=false [CONTAINER]=bp [CONTAINER_PORT]=80 [DEST]=e [DEVICE]=/dev/null [DIR]=d [DOMAIN]=localhost
  [END_PATTERN]=bye [EXT]=txt [FILE]=f.txt [FILE1]=f.txt [FILE2]=g.txt [FILE3]=h.txt [GATEWAY]=127.0.0.1 [GROUP]=nogroup [HOST]=127.0.0.1 [IP]=127.0.0.1
  [JUMP_HOST]=127.0.0.1 [HOST_PORT]=8080 [PORT]=8080 [LOCAL_PORT]=8081 [REMOTE_PORT]=8082 [IFACE]=lo [IMAGE]=debian [KEY]=token [KEYWORD]=hello
  [OLD]=hello [PATTERN]=hello [PATTERN1]=hello [START_PATTERN]=hello [TEXT]=hello [WORD]=hello [NEW]=bye [PATTERN2]=bye [KEY_FILE]=key [LINK]=l
  [MAC]=02:00:00:00:00:01 [MESSAGE]=msg [NAME]=bp [NEW_PATH]=h.txt [NUMBER]=1 [OLD_PATH]=f.txt [PACKAGE]=hello [PID]=1 [PID1]=1 [PID2]=1
  [PREFIX]=8 [SERVICE]=ssh [SRC]=d [TARGET]=f.txt [TOKEN]=abc [TYPE]=ext4 [URL]=http://127.0.0.1:9/ [USER]=nobody [VALUE]=x)
rows() { awk -F'\t' 'NF == 3' "$TSV"; }
line() { printf '%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$(grep -v '^WARNING: apt does not' <<< "$4" | grep -m1 . | cut -c1-200)"; }
fill() { # placeholders as in the app: a run of A-Z 0-9 _ that starts with A-Z, 2+ chars, not after -, not a literal
  local c=$1 out= p r
  while [[ $c =~ ^([^A-Z0-9_]*)([A-Z0-9_]+)(.*)$ ]]; do
    p=${BASH_REMATCH[1]} r=${BASH_REMATCH[2]} c=${BASH_REMATCH[3]}; out+=$p
    if [[ $r =~ ^[A-Z].+ && ${out: -1} != - && ! " NR NF END HEAD MEM CPU PERCENT_MEM PERCENT_CPU " =~ " $r " ]]; then
      [ -n "${FX[$r]}" ] || { echo "no fixture for $r"; return 1; }; out+=${FX[$r]}
    else out+=$r; fi
  done
  echo "$out$c"
}
inside() { # in the container, as root: run every command against fresh fixtures
  echo "127.0.0.1 $(hostname)" >> /etc/hosts; export TERM=xterm LINES=40 COLUMNS=120; mkdir -p /fx/d && cd /fx && printf 'hello world\nbye\n' | tee f.txt f.txt... d/f.txt > g.txt && echo k > key && ln -s f.txt l
  setpriv --reuid=nobody --regid=nogroup --clear-groups sleep 7200 > /dev/null 2>&1 &
  tar -czf a.tar.gz d; cp a.tar.gz a; tar -cf a.tar d; tar -cJf a.tar.xz d 2> /dev/null
  git config --global user.name bp; git config --global user.email bp@example.com; git init -q . && git checkout -q -b main && git add -A && git commit -qm init
  local n=0 tool cmd desc out rc s
  while IFS=$TAB read -r tool cmd desc; do
    echo "$((++n))/$TOTAL $cmd" >&2
    command -v "$tool" > /dev/null || { [ "$tool" = "$gone" ] || line MISSING "$tool" "$(rows | grep -c "^$tool$TAB") commands" ""; gone=$tool; continue; }
    out=$(fill "$cmd") || { line SKIP "$tool" "$cmd" "$out"; continue; }
    [ "$tool" != htop ] || out="script -qec $(printf %q "$out") /dev/null"; rm -rf /w; cp -a /fx /w; cd /w; out=$(timeout -k 2 10 bash -c "$out" < /dev/null 2>&1); rc=$?
    [[ $rc =~ ^(0|124|137)$ || ($rc = 1 && -z $out) ]] && continue
    s=SKIP; grep -qE -- "$FAILRE" <<< "$out" && s=FAIL; line $s "$tool" "$cmd" "$out"
  done < <(rows)
}
host() { # never runs a command from the data file and never calls sudo: only TOOL --help, --version and man
  export PAGER=cat MANPAGER=cat SYSTEMD_PAGER= MANWIDTH=200; set -f; local tool cmd desc seg w o sub bad help mans last
  probe() { timeout 5 "$@" < /dev/null 2>&1; }; known() { grep -qE -- "(^|[^[:alnum:]-])$1$2" <<< "$o"; }
  while IFS=$TAB read -r tool cmd desc; do
    command -v "$tool" > /dev/null || { [ "$tool" = "$last" ] || line MISSING "$tool" "$(rows | grep -c "^$tool$TAB") commands" ""; last=$tool; continue; }
    if [ "$tool" != "$last" ]; then last=$tool; mans=
      case $tool in ssh|ping|ip) w=-V;; *) w=--version;; esac; line INFO "$tool" "$(probe "$tool" $w | grep -m1 .)" ""
      for w in "$tool" $([ "$tool" = apt ] && echo apt-get); do [[ $(man -w "$w" 2> /dev/null) == /* ]] && mans+=" $w"; done
      help=$(probe "$tool" --help; for w in $mans; do probe man "$w"; done)
    fi
    seg=$(sed -E "s/'[^']*'//g; s/\"[^\"]*\"//g; s/\\$\([^)]*\)//g; s/^sudo //; s/ -exec .*//; s/ (\||&&|;|>) /\n/g" <<< "$cmd" | grep "^$tool ")
    o=$help bad=; read -r _ sub _ <<< "$seg"
    if [[ ($tool = git || $tool = docker) && $sub =~ ^[a-z-]+$ ]]; then
      o+=$'\n'$(if [ $tool = git ]; then probe git "$sub" -h; probe man "git-$sub"; else probe docker "$sub" --help; fi)
      w=$(grep -m1 -E "is not a (git|docker) command" <<< "$o") && { line FAIL "$tool" "$cmd" "$w"; continue; }
    fi
    for w in $seg; do
      if [[ $w =~ ^--[a-z] ]]; then known "${w%%=*}" '([^[:alnum:]-]|$)' || { bad=$w; break; }
      elif [[ $w =~ ^-[A-Za-z][A-Za-z0-9]*$ ]] && ! known "$w" '([^[:alnum:]]|$)'; then
        for ((i = 1; i < ${#w}; i++)); do known "-${w:i:1}" '([^[:alnum:]]|$)' || { bad=$w; break 2; }; done
      fi
    done
    if [ -z "$bad" ]; then :; elif [ -n "$mans" ]; then line FAIL "$tool" "$cmd" "option $bad is not in $tool --help or man$mans"
    else line SKIP "$tool" "$cmd" "no man page, and $tool --help does not list $bad"; fi
  done < <(rows)
}
TOTAL=$(rows | wc -l)
trap 's="# STOPPED early: commands not listed above were not run"; echo "$s" >> "$REPORT"; echo "$s" >&2; exit 130' INT TERM
case $1 in
  --inside) [ -f /.dockerenv ] || { echo 'Refusing: not inside a container'; exit 2; }; inside; exit;;
  --host) echo "# bashpedia selftest $(date '+%F %R') mode=host" > "$REPORT"; host >> "$REPORT";;
  *) IMAGE=${1:-$(. /etc/os-release; echo "$ID:$VERSION_ID")}; C=bashpedia-selftest-$$
    command -v docker > /dev/null && [[ $IMAGE =~ ^(debian|ubuntu) ]] || { echo "Needs Docker and a debian or ubuntu image; or run: bash $0 --host"; exit 2; }
    echo "# bashpedia selftest $(date '+%F %R') mode=container image=$IMAGE" > "$REPORT"; trap 'docker rm -f $C > /dev/null 2>&1' EXIT
    docker run -d --rm --name $C -v "$DIR:/bp:ro" "$IMAGE" sleep 7200 > /dev/null || exit 2
    docker exec $C sh -c 'apt-get update -q > /dev/null; for p in sudo procps htop less gawk sed grep findutils tar xz-utils curl git openssh-client iproute2 net-tools iputils-ping iperf3 ufw docker-cli docker-compose systemd rsync psmisc lsof bind9-dnsutils cron vim tmux; do DEBIAN_FRONTEND=noninteractive apt-get install -qy --no-install-recommends $p > /dev/null 2>&1; done' >&2 & wait $!
    docker network disconnect bridge $C; docker exec $C bash /bp/selftest.sh --inside >> "$REPORT" & wait $!;;
esac
s=$(awk -F'\t' -v total="$TOTAL" '$1 == "FAIL" { f++ } $1 == "SKIP" { s++ } $1 == "MISSING" { m += $3 }
  END { printf "# OK %d FAIL %d SKIP %d MISSING %d (total %d)\n", total - f - s - m, f, s, m, total; exit f > 0 }' "$REPORT"); rc=$? # not tee: it is a data tool, so tests stub it
echo "$s" >> "$REPORT"; echo "$s"; exit $rc
