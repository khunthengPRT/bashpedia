# Runs data-file commands for real. ONLY on a throwaway machine such as a GitHub runner: it uses sudo and changes the system.
[ "$CI" = true ] || { echo 'Refusing to run outside CI'; exit 1; }
export SHELL=/bin/bash # script -c runs commands with $SHELL; process substitution needs bash
DATA=$(cut -f2 "$PWD/data/commands.tsv"); HERE=$PWD/tests; W=$(mktemp -d); TESTED=; FAILED=0

# t COMMAND 'PLACEHOLDER=value ...' CHECK: run a command exactly as in the data file, then CHECK ($out is its output)
fill() {
  cmd=$1; grep -qxF -- "$1" <<< "$DATA" || echo "::error::not in the data file: $1"
  for p in $2; do cmd=${cmd//"${p%%=*}"/${p#*=}}; done
  TESTED+=$1$'\n'; [ -z "$PTY" ] || cmd="script -qec $(printf %q "$cmd") /dev/null"
}
verify() { if eval "$2"; then echo "ok: $1"; else FAILED=1; echo "::error::$1 | check: $2 | got: $(head -c 400 <<< "$out" | tr '\n' '~')"; fi; }
t() { fill "$1" "$2"; out=$(printf %b "$IN" | timeout "${T:-20}" $RUN bash -c "$cmd" 2>&1); verify "$1" "$3"; }
live() { fill "$1" "$2"; timeout 6 bash -c "$cmd" > "$W/live" 2>&1 < /dev/null & sleep 3; out=$(cat "$W/live"); verify "$1" "$3"; wait $!; } # checked while it runs
has() { local s; for s; do grep -qE -- "$s" <<< "$out" || return 1; done; }
no() { ! grep -qE -- "$1" <<< "$out"; }
mode() { [ "$(stat -c %a "$1")" = "$2" ]; }
dir() { mkdir -p "$W/$1"; cd "$W/$1"; }

dir find; mkdir -p d/sub/target; echo hello > d/a.txt; echo bye > d/sub/b.TXT; echo x > d/My_Report.md; touch d/empty d/target
truncate -s 150M d/sub/big.bin; echo x > d/old.log; touch -d '40 days ago' d/old.log
t "find DIR -name '*.EXT'" 'DIR=d EXT=txt' '[ "$out" = d/a.txt ]'
t "find DIR -iname '*NAME*'" 'DIR=d NAME=report' '[ "$out" = d/My_Report.md ]'
t "find DIR -type d -name 'NAME'" 'DIR=d NAME=target' '[ "$out" = d/sub/target ]'
t 'find DIR -type f -size +100M' 'DIR=d' '[ "$out" = d/sub/big.bin ]'
t "find DIR -type f -printf '%s %p\\n' | sort -rn | head" 'DIR=d' '[ "${out%%$'"'\n'"'*}" = "157286400 d/sub/big.bin" ]'
t 'find DIR -type f -mtime -1' 'DIR=d' 'has d/a.txt && no old.log'
t "find DIR -type f -name '*.EXT' -exec grep -l 'PATTERN' {} +" 'DIR=d EXT=txt PATTERN=hello' '[ "$out" = d/a.txt ]'
t 'find DIR -maxdepth 1 -type f' 'DIR=d' 'has d/a.txt && no sub'
t 'find DIR -type f -empty' 'DIR=d' 'has d/empty && no a.txt'
t 'find DIR -type f -mtime +30 -delete' 'DIR=d' '[ ! -e d/old.log ] && [ -e d/a.txt ]'

dir www; echo file-content > f.txt; head -c 500000 /dev/urandom > big.bin
python3 "$HERE/server.py" 2> "$W/web.log" & python3 -c 'import socket,time; s=socket.socket(type=socket.SOCK_DGRAM); s.bind(("127.0.0.1",8124)); time.sleep(999)' &
sleep 2; exec 9<> /dev/tcp/127.0.0.1/8123 # keeps one connection open
t 'sudo ss -tulpn' '' 'has ":8123.*python3" ":8124.*python3"'
t "sudo ss -tlnp 'sport = :PORT'" 'PORT=8123' 'has ":8123.*python3" && [ "$(wc -l <<< "$out")" = 2 ]'
t 'ss -tn' '' 'has "ESTAB.*127.0.0.1:8123" && no LISTEN'
t 'sudo ss -tnp' '' 'has "ESTAB.*:8123.*pid="'
t 'ss -tn dst IP' 'IP=127.0.0.1' 'has "ESTAB.*127.0.0.1:8123"'
t 'ss -tan' '' 'has LISTEN ESTAB'
t 'ss -uln' '' 'has "UNCONN.*:8124"'
t 'ss -s' '' 'has "^TCP:"'
t 'ss -tin' '' 'has rtt:'
t 'ss -xl' '' 'has "u_str +LISTEN"'
exec 9>&-

dir curl; U=URL=http://127.0.0.1:8123
t 'curl URL' "$U/f.txt" 'has file-content'
t 'curl -LO URL' "$U/redir/f.txt" 'cmp f.txt ../www/f.txt'
t 'curl -L -o FILE URL' "FILE=got.txt $U/redir/f.txt" 'cmp got.txt ../www/f.txt'
t 'curl -I URL' "$U/f.txt" 'has "200 OK" && no file-content'
t "curl -H 'Content-Type: application/json' -d '{\"KEY\": \"VALUE\"}' URL" "$U/echo" 'has ^POST application/json "\"KEY\": \"VALUE\""'
t "curl -H 'Authorization: Bearer TOKEN' URL" "TOKEN=abc $U/echo" 'has "Authorization: Bearer abc"'
t "curl -F 'file=@FILE' URL" "FILE=f.txt $U/echo" 'has multipart/form-data file-content'
t 'curl -v URL' "$U/f.txt" 'has "^> GET" "^< HTTP" file-content'
t "curl -s -o /dev/null -w '%{http_code}\\n' URL" "$U/f.txt" '[ "$out" = 200 ]'
head -c 1000 ../www/big.bin > big.bin
t 'curl -C - -LO URL' "$U/big.bin" 'cmp big.bin ../www/big.bin && grep -q "big.bin.* 206" "$W/web.log"'

dir unit; unit() { printf '[Unit]\nDescription=%s\n[Service]\n%s\nExecStart=%s\n[Install]\nWantedBy=multi-user.target\n' "$2" "$4" "$3" | sudo tee "/etc/systemd/system/$1.service" > /dev/null; }
bptest() { unit bptest "$1" "/bin/sh -c 'echo bp-started; exec sleep infinity'" "ExecReload=/bin/sh -c 'echo bp-reloaded'"; }
bptest old; unit bpfail fail /bin/false; sudo systemctl daemon-reload; bptest new
t 'sudo systemctl daemon-reload' '' 'systemctl show -p Description bptest | grep -q new'
t 'sudo systemctl start SERVICE' 'SERVICE=bptest' 'systemctl is-active bptest'
t 'systemctl status SERVICE' 'SERVICE=bptest' 'has "active \(running\)"'
t 'systemctl list-units --type=service --state=running' '' 'has bptest.service'
pid=$(systemctl show -p MainPID bptest)
t 'sudo systemctl reload SERVICE' 'SERVICE=bptest' 'sudo journalctl -u bptest | grep -q bp-reloaded && [ "$(systemctl show -p MainPID bptest)" = "$pid" ]'
t 'sudo systemctl restart SERVICE' 'SERVICE=bptest' 'systemctl is-active bptest && [ "$(systemctl show -p MainPID bptest)" != "$pid" ]'
t 'sudo systemctl stop SERVICE' 'SERVICE=bptest' '! systemctl is-active bptest'
t 'sudo systemctl enable --now SERVICE' 'SERVICE=bptest' 'systemctl is-active bptest && systemctl is-enabled bptest'
sudo systemctl start bpfail; sleep 1; t 'systemctl --failed' '' 'has bpfail.service'
logger -p user.err bp-error
live 'sudo journalctl -u SERVICE -f' 'SERVICE=bptest' 'has bp-started'
t 'sudo journalctl -u SERVICE -n 100' 'SERVICE=bptest' 'has bp-started && [ "$(wc -l <<< "$out")" -le 101 ]'
t 'sudo journalctl -u SERVICE --since today' 'SERVICE=bptest' 'has bp-started'
t "sudo journalctl --since '1 hour ago'" '' 'has bp-started bp-error'
t 'sudo journalctl -p err -b' '' 'has bp-error && no bp-started'
t 'sudo journalctl -k' '' 'has "Linux version"'
t 'sudo journalctl -b -1' '' 'has .' # a fresh machine may have no previous boot
logger bp-last; sleep 1; t 'sudo journalctl -r' '' 'head -n 30 <<< "$out" | grep -q bp-last'
t 'sudo journalctl --disk-usage' '' 'has "take up .*[0-9]"'
t 'sudo journalctl --vacuum-time=7d' '' 'has "Vacuuming done"'
t 'sudo systemctl disable --now SERVICE' 'SERVICE=bptest' '! systemctl is-active bptest && ! systemctl is-enabled bptest'

dir ssh; sudo useradd -m bp; pw=$(openssl rand -hex 8); echo "bp:$pw" | sudo chpasswd; sudo chsh -s /bin/bash bp
sudo systemctl stop ssh.socket ssh 2> /dev/null; sudo mkdir -p /run/sshd; sudo ssh-keygen -A > /dev/null
sudo /usr/sbin/sshd -p 22 -p 2222 -o PasswordAuthentication=yes -o PerSourcePenalties=no -o MaxStartups=100; mkdir -p ~/.ssh; sleep 1
for h in localhost 127.0.0.1; do ssh-keyscan -p 22 $h; ssh-keyscan -p 2222 $h; done >> ~/.ssh/known_hosts 2> /dev/null
IN='\n\n\n' t 'ssh-keygen -t ed25519' '' '[ -f ~/.ssh/id_ed25519 ] && [ -f ~/.ssh/id_ed25519.pub ]'
RUN="sshpass -p $pw" t 'ssh-copy-id USER@HOST' 'USER=bp HOST=localhost' 'ssh -o BatchMode=yes bp@localhost true'
IN='whoami\n' t 'ssh USER@HOST' 'USER=bp HOST=localhost' 'has ^bp$'
IN='whoami\n' t 'ssh -p PORT USER@HOST' 'PORT=2222 USER=bp HOST=localhost' 'has ^bp$'
IN='whoami\n' t 'ssh -i KEY_FILE USER@HOST' "KEY_FILE=$HOME/.ssh/id_ed25519 USER=bp HOST=localhost" 'has ^bp$'
t "ssh USER@HOST 'COMMAND'" 'USER=bp HOST=localhost COMMAND=whoami' '[ "$out" = bp ]'
IN='whoami\n' t 'ssh -J USER@JUMP_HOST USER@HOST' 'USER=bp JUMP_HOST=127.0.0.1 HOST=localhost' 'has ^bp$'
live 'ssh -N -L LOCAL_PORT:localhost:REMOTE_PORT USER@HOST' 'LOCAL_PORT=8201 localhost:REMOTE=127.0.0.1:REMOTE REMOTE_PORT=8123 USER=bp HOST=localhost' 'curl -s localhost:8201/f.txt | grep -q file-content'
live 'ssh -N -R REMOTE_PORT:localhost:LOCAL_PORT USER@HOST' 'REMOTE_PORT=8202 localhost:LOCAL=127.0.0.1:LOCAL LOCAL_PORT=8123 USER=bp HOST=localhost' 'curl -s localhost:8202/f.txt | grep -q file-content'
live 'ssh -N -D 1080 USER@HOST' 'USER=bp HOST=localhost' 'curl -s --socks5 localhost:1080 http://127.0.0.1:8123/f.txt | grep -q file-content'

dir tar; mkdir p out; echo hi > p/f.txt; echo skip > p/x.log; echo more > extra.txt; tar -cf c.tar p
t 'tar -czf ARCHIVE.tar.gz DIR' 'ARCHIVE=a DIR=p' 'gzip -t a.tar.gz'
t 'tar -tf ARCHIVE' 'ARCHIVE=a.tar.gz' 'has p/f.txt p/x.log'
t 'tar -xf ARCHIVE -C DIR' 'ARCHIVE=a.tar.gz DIR=out' '[ -f out/p/f.txt ]'
t 'tar -cJf ARCHIVE.tar.xz DIR' 'ARCHIVE=a DIR=p' 'xz -t a.tar.xz'
t "tar --exclude='PATTERN' -czf ARCHIVE.tar.gz DIR" 'PATTERN=*.log ARCHIVE=b DIR=p' 'tar -tf b.tar.gz | grep -q f.txt && ! tar -tf b.tar.gz | grep -q x.log'
t 'tar -rf ARCHIVE.tar FILE' 'ARCHIVE=c FILE=extra.txt' 'tar -tf c.tar | grep -q extra.txt && tar -tf c.tar | grep -q p/f.txt'
t "tar -czf - DIR | ssh USER@HOST 'cat > ARCHIVE.tar.gz'" 'DIR=p USER=bp HOST=localhost ARCHIVE=remote' 'ssh bp@localhost tar -tf remote.tar.gz | grep -q p/f.txt'
rm -r p; t 'tar -xf ARCHIVE FILE' 'ARCHIVE=a.tar.gz FILE=p/f.txt' '[ -f p/f.txt ] && [ ! -e p/x.log ]'
rm -r p; t 'tar -xf ARCHIVE' 'ARCHIVE=a.tar.xz' '[ -f p/f.txt ] && [ -f p/x.log ]'
t 'tar -xf ARCHIVE --strip-components=1' 'ARCHIVE=a.tar.gz' '[ -f f.txt ]'

dir df; mkdir full; sudo mount -t tmpfs -o size=1M none full; sudo head -c 950000 /dev/zero | sudo tee full/x > /dev/null
t 'df -h' '' 'has Avail " /$"'
t 'df -h .' '' '[ "$(wc -l <<< "$out")" = 2 ]'
t 'df -hT' '' 'has Type ext4'
t 'df -i' '' 'has IFree'
t 'df -h --total' '' 'has ^total'
t 'df -h -x tmpfs -x devtmpfs' '' 'has " /$" && no tmpfs'
t 'df -h -t TYPE' 'TYPE=ext4' 'has " /$" && no tmpfs'
t 'df -hl' '' 'has " /$"'
t 'df -h --output=target,size,used,avail,pcent' '' 'has "^Mounted on +Size +Used +Avail +Use%"'
t "df -P | awk 'NR > 1 && \$5+0 > 80'" '' 'has /full$ && no " [0-9]% "'

dir du; mkdir a b; head -c 3M /dev/zero > a/big.dat; head -c 1M /dev/zero > b/s.dat
t 'du -sh DIR' 'DIR=a' 'has "^3.*M.*a$"'
t 'du -sh * | sort -rh' '' '[ "$(cut -f2 <<< "$out" | tr "\n" " ")" = "a b " ]'
t 'du -h --max-depth=1 DIR | sort -rh' 'DIR=.' '[ "$(cut -f2 <<< "$out" | tr "\n" " ")" = ". ./a ./b " ]'
t 'du -ah DIR | sort -rh | head -n 20' 'DIR=.' 'has a/big.dat b/s.dat'
t 'du -ch *.EXT' '*.EXT=a/*.dat' 'has a/big.dat total$'
t "du -sh --exclude='PATTERN' DIR" 'PATTERN=big* DIR=a' 'no "^3"'
t 'du -h --time --max-depth=1 DIR' 'DIR=.' 'has "20[0-9]+-[0-9]+-[0-9]+ "'
fallocate -l 120M a/huge; t 'du -h -t 100M DIR' 'DIR=.' 'has "/a$" && no "/b$"'
mkdir c; truncate -s 50M c/sparse; t 'du -sh --apparent-size DIR' 'DIR=c' 'has ^5[01]M'
T=600 t 'sudo du -xh --max-depth=1 / | sort -rh' '' 'has "/usr$"'

dir chmod; f() { rm -rf f; touch f; chmod "$1" f; }; umask 022
f 644; t 'chmod +x FILE' 'FILE=f' 'mode f 755'
f 777; t 'chmod 644 FILE' 'FILE=f' 'mode f 644'
f 600; t 'chmod 755 FILE' 'FILE=f' 'mode f 755'
f 777; t 'chmod 600 FILE' 'FILE=f' 'mode f 600'
f 644; t 'chmod g+w FILE' 'FILE=f' 'mode f 664'
f 664; t 'chmod a-w FILE' 'FILE=f' 'mode f 444'
f 666; t 'chmod o-rwx FILE' 'FILE=f' 'mode f 660'
f 644; touch g; chmod 751 g; t 'chmod --reference=FILE1 FILE2' 'FILE1=g FILE2=f' 'mode f 751'
mkdir d; t 'chmod 700 DIR' 'DIR=d' 'mode d 700'
touch d/x d/y; chmod 777 d d/x; chmod 666 d/y; t 'chmod -R u=rwX,go=rX DIR' 'DIR=d' 'mode d 755 && mode d/x 755 && mode d/y 644'

dir git; git config --global user.name bp; git config --global user.email bp@example.com; git config --global init.defaultBranch main
git init -q --bare r.git; git clone -q r.git one 2> /dev/null; cd one; echo 1 > f; git add f; git commit -qm first; git push -qu origin main; git clone -q ../r.git ../two
echo 2 >> f; t 'git status' '' 'has "modified: +f"'
t 'git diff' '' 'has "^\+2"'
echo n > new; t 'git add -A' '' '[ "$(git diff --cached --name-only | wc -l)" = 2 ]'
t "git commit -m 'MESSAGE'" 'MESSAGE=second' '[ "$(git log -1 --format=%s)" = second ]'
git switch -qc topic; t 'git push -u origin HEAD' '' '[ "$(git -C ../r.git log -1 --format=%s topic)" = second ] && [ "$(git rev-parse --abbrev-ref @{u})" = origin/topic ]'
git switch -q main; git push -q origin main 2> /dev/null; cd ..; t 'git clone URL' 'URL=r.git' '[ "$(git -C r log -1 --format=%s)" = second ]'
cd two; echo z > z; git add z; git commit -qm mine; t 'git pull --rebase' '' '[ "$(git log --format=%s | head -2 | tr "\n" " ")" = "mine second " ]'
git branch feat; t 'git switch BRANCH' 'BRANCH=feat' '[ "$(git branch --show-current)" = feat ]'
t 'git log --oneline --graph --all' '' 'has "^\* .*mine" second'
t 'git reset --soft HEAD~1' '' '[ "$(git log -1 --format=%s)" = second ] && [ "$(git diff --cached --name-only)" = z ]'

dir grep; printf '# comment\nhello world\n\nHELLO again\nhelloworld\ntoken=s3cret\nphone 555-1234\nbye\na.b\naxb\n' > t
mkdir src node_modules; echo needle > src/a.txt; echo needle > src/b.md; echo nothing > src/none.txt; echo needle > node_modules/c.txt; printf 'needle\0' > src/bin.dat
t "grep -rn 'PATTERN' DIR" 'PATTERN=needle DIR=src' 'has "src/a.txt:1:needle" "src/b.md:1:needle"'
t "grep -i 'PATTERN' FILE" 'PATTERN=hello FILE=t' '[ "$(wc -l <<< "$out")" = 3 ]'
t "grep -v 'PATTERN' FILE" 'PATTERN=hello FILE=t' 'has "^bye$" "^HELLO" && no "^hello"'
t "grep -C 3 'PATTERN' FILE" 'PATTERN=phone FILE=t' '[ "$(wc -l <<< "$out")" = 7 ] && has ^HELLO ^a.b'
t "grep -c 'PATTERN' FILE" 'PATTERN=hello FILE=t' '[ "$out" = 2 ]'
t "grep -rl 'PATTERN' DIR" 'PATTERN=needle DIR=src' 'has src/a.txt src/b.md && no "none|:"'
t "grep -w 'WORD' FILE" 'WORD=hello FILE=t' '[ "$out" = "hello world" ]'
t "grep -E 'PATTERN1|PATTERN2' FILE" 'PATTERN1=bye PATTERN2=phone FILE=t' '[ "$(wc -l <<< "$out")" = 2 ]'
t "grep -o 'PATTERN' FILE" 'PATTERN=world FILE=t' '[ "$(sort -u <<< "$out")" = world ] && [ "$(wc -l <<< "$out")" = 2 ]'
t "grep -rn --include='*.EXT' 'PATTERN' DIR" 'EXT=md PATTERN=needle DIR=src' 'has src/b.md && no a.txt'

dir ps; sleep 300 & sp=$!; bash -c 'exec -a bpsleeper sleep 300' & bash -c 'sleep 0.1 & exec sleep 300' & script -qec 'sleep 300' /dev/null > /dev/null & sleep 1
t 'ps aux' '' 'has "^USER +PID" "sleep 300"'
t 'ps -ef' '' 'has "^UID +PID +PPID"'
t 'ps aux --sort=-%mem | head -n 11' '' '[ "$(wc -l <<< "$out")" = 11 ]'
t 'ps aux --sort=-%cpu | head -n 11' '' '[ "$(wc -l <<< "$out")" = 11 ]'
t 'ps -ef --forest' '' 'has "\\\\_ "'
t 'ps -fp PID' "PID=$sp" 'has "sleep 300" && [ "$(wc -l <<< "$out")" = 2 ]'
t 'ps -fu USER' "USER=$(whoami)" 'has "sleep 300"'
t 'ps -C NAME -o pid,etime,args' 'NAME=sleep' 'has ELAPSED "sleep 300"'
t 'ps -T -p PID' "PID=$sp" 'has SPID'
t "ps -eo pid,ppid,stat,comm | awk 'NR==1 || \$3 ~ /^Z/'" '' 'has "^ +[0-9]+ +[0-9]+ Z"'

dir htop; export TERM=xterm-256color LINES=300 COLUMNS=200
ht() { PTY=1 T=3 t "$1" "$2" "drawn && ${3:-true}"; }; drawn() { has "Load average" && no "unrecognized|invalid|Error"; }
ht 'htop' ''; ht 'htop -t' ''; ht 'htop -u USER' "USER=$(whoami)" 'has sleep'
ht 'htop -p PID1,PID2' "PID1=$sp PID2=$$" 'has sleep && no bpsleeper'
ht 'htop -s PERCENT_MEM' ''; ht 'htop -s PERCENT_CPU' ''; ht 'htop -F NAME' 'NAME=bpsleeper' 'has bpsleeper'
ht 'htop -d 10' ''; ht 'htop --readonly' ''; t 'htop --sort-key help' '' 'has PERCENT_CPU'

dir iperf; unset LINES COLUMNS; H=HOST=localhost
live 'iperf3 -s' '' 'ss -tln | grep -q :5201'
t 'iperf3 -s -D' '' 'sleep 1; ss -tln | grep -q :5201'; iperf3 -s -D -p 5202; sleep 1
t 'iperf3 -c HOST' "$H" 'has sender receiver'
t 'iperf3 -c HOST -R' "$H" 'has "Reverse mode" receiver'
t 'iperf3 -c HOST --bidir' "$H" 'has RX-C TX-C'
t 'iperf3 -c HOST -P 4' "$H" 'has "\[SUM\].*receiver"'
T=60 t 'iperf3 -c HOST -t 30' "$H" 'has "0.00-30.0"'
t 'iperf3 -c HOST -u -b 100M' "$H" 'has Jitter'
t 'iperf3 -c HOST -p 5202' "$H" 'has "port 5202" receiver'
t 'iperf3 -c HOST -J > result.json' "$H" 'python3 -c "import json; json.load(open(\"result.json\"))"'
pkill iperf3

dir ip; up() { ip link show bp0 | grep -q ',UP[,>]'; }; gw=$(ip route show default | awk '{ print $3; exit }'); sudo ip link add bp0 type dummy
t 'sudo ip link set IFACE up' 'IFACE=bp0' 'up'
t 'sudo ip addr add IP/PREFIX dev IFACE' 'IP=10.99.0.1 PREFIX=24 IFACE=bp0' 'ip a show bp0 | grep -q 10.99.0.1/24'
t 'ip -br a' '' 'has "^lo +UNKNOWN +127.0.0.1" "^bp0 .*10.99.0.1/24"'
t 'ip a show dev IFACE' 'IFACE=bp0' 'has 10.99.0.1/24 && no 127.0.0.1'
t 'ip route' '' 'has "^default via" "10.99.0.0/24 dev bp0"'
sudo ip route add 10.98.0.0/24 via 10.99.0.2; t 'ip route get IP' 'IP=10.98.0.5' 'has "via 10.99.0.2 dev bp0"'; sudo ip route del 10.98.0.0/24
sudo ip neigh replace 10.99.0.9 lladdr 02:00:00:00:00:09 dev bp0 nud stale
t 'ip neigh' '' 'has "10.99.0.9 dev bp0 lladdr 02:00:00:00:00:09"'
t 'sudo ip addr del IP/PREFIX dev IFACE' 'IP=10.99.0.1 PREFIX=24 IFACE=bp0' '! ip a show bp0 | grep -q 10.99.0.1'
t 'sudo ip link set IFACE down' 'IFACE=bp0' '! up'
t 'sudo ip route replace default via GATEWAY' "GATEWAY=$gw" 'ip route show default | grep -q "via $gw" && curl -sI https://github.com > /dev/null'
sudo ip link del bp0

dir docker; docker pull -q nginx:alpine > /dev/null
t 'docker run -d --name NAME -p HOST_PORT:CONTAINER_PORT IMAGE' 'NAME=bpweb HOST_PORT=8300 CONTAINER_PORT=80 IMAGE=nginx:alpine' 'curl -s --retry 5 --retry-all-errors localhost:8300 | grep -q nginx'
PTY=1 IN='echo bp-$((1+1))\nexit\n' t 'docker run --rm -it IMAGE sh' 'IMAGE=nginx:alpine' 'has bp-2'
PTY=1 IN='echo bp-$((1+1))\nexit\n' t 'docker exec -it CONTAINER sh' 'CONTAINER=bpweb' 'has bp-2'
live 'docker logs -f --tail 100 CONTAINER' 'CONTAINER=bpweb' 'has nginx'
printf 'FROM nginx:alpine\n' > Dockerfile; t 'docker build -t IMAGE .' 'IMAGE=bpimage' 'docker image inspect bpimage > /dev/null'
t 'docker images' '' 'has bpimage'
t 'docker stop CONTAINER' 'CONTAINER=bpweb' '! docker ps | grep -q bpweb'
t 'docker ps -a' '' 'has "Exited.*bpweb"'
printf 'services:\n  web:\n    image: nginx:alpine\n' > compose.yaml; T=60 t 'docker compose up -d' '' 'docker compose ps | grep -q Up'
T=60 IN='y\n' t 'docker system prune' '' '! docker ps -a | grep -q bpweb && docker compose ps | grep -q Up'

dir apt; export DEBIAN_FRONTEND=noninteractive; P=PACKAGE=hello; hold() { sudo apt-mark "$1" $(apt list --upgradable 2> /dev/null | cut -d/ -f1 | tail -n +2) > /dev/null; }
T=300 t 'sudo apt update' '' 'has "Reading package lists"'
t 'apt search KEYWORD' 'KEYWORD=hello' 'has ^hello/'
t 'apt show PACKAGE' "$P" 'has "^Package: hello"'
IN='y\n' T=120 t 'sudo apt install PACKAGE' "$P" 'command -v hello > /dev/null'
t 'apt list --installed' '' 'has ^hello/'
IN='y\n' T=120 t 'sudo apt remove PACKAGE' "$P" '! command -v hello'
sudo apt-get install -qy hello > /dev/null; IN='y\n' T=120 t 'sudo apt purge PACKAGE' "$P" '! dpkg -s hello > /dev/null 2>&1'
IN='y\n' T=300 t 'sudo apt autoremove' '' 'has "upgraded|Upgrading"'
t 'apt list --upgradable' '' 'has ^Listing'
hold hold; T=120 t 'sudo apt upgrade' '' 'has "0 upgraded|Upgrading: 0"'; hold unhold

dir ufw; added() { sudo ufw show added | grep -qF -- "$1"; }
t 'sudo ufw allow 22/tcp' '' 'added "ufw allow 22/tcp"'
t 'sudo ufw allow from IP to any port PORT proto tcp' 'IP=10.97.0.5 PORT=8080' 'added "allow from 10.97.0.5 to any port 8080 proto tcp"'
t 'sudo ufw limit 22/tcp' '' 'added "ufw limit 22/tcp"'
t 'sudo ufw prepend deny from IP' 'IP=10.97.0.9' 'added "ufw deny from 10.97.0.9"'
t 'sudo ufw default deny incoming' '' "has \"incoming policy changed to 'deny'\""
IN='y\n' t 'sudo ufw enable' '' 'sudo ufw status | grep -q "Status: active"'
t 'sudo ufw status verbose' '' 'has "Status: active" "deny \(incoming\), allow \(outgoing\)"'
t 'sudo ufw status numbered' '' 'has "^\[ 1\] .*10.97.0.9"'
IN='y\n' t 'sudo ufw delete NUMBER' 'NUMBER=1' '! sudo ufw status | grep -q 10.97.0.9'
t 'sudo ufw disable' '' 'has "stopped and disabled"'; sudo ufw --force reset > /dev/null

dir tail; seq 1 200 > n; seq 1000 > big; printf 'a\nb\n' > f1; printf 'c\nd\n' > f2; echo old > lg; : > lg2
grow() { (sleep 1; eval "$1") > /dev/null 2>&1 & }
t 'tail -n 100 FILE' 'FILE=n' '[ "$(wc -l <<< "$out")" = 100 ] && has ^101$'
t 'tail -n +2 FILE' 'FILE=n' '[ "$(head -1 <<< "$out")" = 2 ] && [ "$(wc -l <<< "$out")" = 199 ]'
t 'tail -c 1K FILE' 'FILE=big' '[ ${#out} = 1023 ]'
t 'tail -q -n 5 FILE1 FILE2' 'FILE1=f1 FILE2=f2' 'no "==>" && [ "$(wc -l <<< "$out")" = 4 ]'
grow 'echo new >> lg'; live 'tail -f FILE' 'FILE=lg' 'has ^old$ ^new$'
grow 'mv lg lg.1; echo rotated > lg'; live 'tail -F FILE' 'FILE=lg' 'has ^rotated$'
grow 'echo 201 >> n'; live 'tail -n 20 -f FILE' 'FILE=n' '[ "$(head -1 <<< "$out")" = 181 ] && has ^201$'
grow 'printf "ok\nerror x\n" >> lg2'; live "tail -f FILE | grep --line-buffered 'PATTERN'" 'FILE=lg2 PATTERN=error' '[ "$out" = "error x" ]'
live 'tail -f FILE1 FILE2' 'FILE1=f1 FILE2=f2' 'has "==> f1 <==" "==> f2 <=="'
k=$(bash -c 'sleep 2 > /dev/null 2>&1 & echo $!'); s=$SECONDS; t 'tail -f --pid=PID FILE' "PID=$k FILE=f1" 'has ^b$ && [ $((SECONDS - s)) -lt 10 ]'

dir kill; cp "$(command -v bash)" bpnap; mkfifo fifo; nap() { $1 "$PWD/bpnap" -c 'read -t 300 <> "$0"' "$PWD/fifo" $2 > /dev/null 2>&1 & echo $!; }; gone() { sleep 0.5; ! ps -o stat= -p "$1" | grep -qv '^Z'; }
k=$(nap); t 'kill PID' "PID=$k" "gone $k"
k=$(nap); t 'kill -9 PID' "PID=$k" "gone $k"
k=$(nap); t 'kill -HUP PID' "PID=$k" "gone $k"
k=$(nap); t 'kill -STOP PID' "PID=$k" '[ "$(ps -o stat= -p $k | cut -c1)" = T ]'; kill -9 $k
k=$(nap); t 'kill -0 PID && echo alive' "PID=$k" '[ "$out" = alive ]'; kill $k
k=$(nap "sudo"); t 'sudo kill PID' "PID=$k" "gone $k"
k=$(nap "" bpkillme); t "pkill -f 'PATTERN'" 'PATTERN=bpkillme' "gone $k"
k=$(nap); t 'killall NAME' 'NAME=bpnap' "gone $k"
k=$(sudo -u bp bash -c 'sleep 300 > /dev/null 2>&1 & echo $!'); t 'sudo pkill -u USER' 'USER=bp' "gone $k"
t 'kill -l' '' 'has SIGKILL SIGHUP'

dir chown; sudo groupadd bpg; touch a b c e; mkdir -p d/s; touch d/s/x; ln -s e l
t 'sudo chown USER FILE' 'USER=bp FILE=a' '[ "$(stat -c %U a)" = bp ]'
t 'sudo chown USER:GROUP FILE' 'USER=bp GROUP=bpg FILE=a' '[ "$(stat -c %U:%G a)" = bp:bpg ]'
t 'stat -c '"'%U:%G'"' FILE' 'FILE=a' '[ "$out" = bp:bpg ]'
t 'sudo chown -R USER:GROUP DIR' 'USER=bp GROUP=bpg DIR=d' '[ "$(stat -c %U:%G d/s/x)" = bp:bpg ]'
t 'sudo chown -R "$(id -un):$(id -gn)" DIR' 'DIR=d' '[ "$(stat -c %U:%G d/s/x)" = "$(id -un):$(id -gn)" ]'
t 'sudo chown -R www-data:www-data DIR' 'DIR=d' '[ "$(stat -c %U:%G d/s/x)" = www-data:www-data ]'
t 'sudo chown -c -R USER DIR' 'USER=root DIR=d' 'has "changed ownership of .d/s/x." && [ "$(stat -c %U d/s/x)" = root ]'
t 'sudo chgrp GROUP FILE' 'GROUP=bpg FILE=b' '[ "$(stat -c %G b)" = bpg ]'
t 'sudo chown --reference=FILE1 FILE2' 'FILE1=a FILE2=c' '[ "$(stat -c %U:%G c)" = bp:bpg ]'
t 'sudo chown -h USER LINK' 'USER=bp LINK=l' '[ "$(stat -c %U l)" = bp ] && [ "$(stat -c %U e)" = "$(id -un)" ]'

dir rsync; mkdir -p src/sub mv c1; echo f > src/sub/f; echo l > src/a.log; echo m > mv/a; echo aaa > c1/f; H='USER=bp HOST=localhost'
t 'rsync -av SRC/ DEST/' 'SRC=src DEST=dst' '[ -f dst/sub/f ] && [ -f dst/a.log ]'
touch dst/extra dst/extra2; t 'rsync -avn --delete SRC/ DEST/' 'SRC=src DEST=dst' 'has "deleting extra" && [ -e dst/extra ]'
t 'rsync -av --delete SRC/ DEST/' 'SRC=src DEST=dst' '[ ! -e dst/extra ] && [ -f dst/sub/f ]'
t 'rsync -avP SRC/ DEST/' 'SRC=src DEST=p' 'has to-chk && [ -f p/sub/f ]'
t "rsync -av --exclude='PATTERN' SRC/ DEST/" 'PATTERN=*.log SRC=src DEST=x' '[ -f x/sub/f ] && [ ! -e x/a.log ]'
t 'rsync -av --remove-source-files SRC/ DEST/' 'SRC=mv DEST=mvd' '[ -f mvd/a ] && [ ! -e mv/a ]'
rsync -a c1/ c2/; echo bbb > c2/f; touch -r c1/f c2/f; t 'rsync -a --checksum SRC/ DEST/' 'SRC=c1 DEST=c2' '[ "$(cat c2/f)" = aaa ]'
t 'rsync -avz SRC/ USER@HOST:DEST/' "$H SRC=src DEST=up" 'sudo test -f /home/bp/up/sub/f'
t 'rsync -avz USER@HOST:SRC/ DEST/' "$H SRC=up DEST=down" '[ -f down/sub/f ]'
t "rsync -av -e 'ssh -p PORT' SRC/ USER@HOST:DEST/" "$H PORT=2222 SRC=src DEST=up2" 'sudo test -f /home/bp/up2/sub/f'

dir free
t 'free -h' '' 'has "^ +total" "^Mem: "'
t 'free -m' '' 'has "^Mem: +[0-9]+ +[0-9]+"'
t 'free -h -t' '' 'has "^Total: "'
t 'free -w -h' '' 'has "buffers +cache"'
live 'free -h -s 2' '' '[ "$(grep -c ^Mem: <<< "$out")" -ge 2 ]'
t 'free -h -c 3 -s 1' '' '[ "$(grep -c ^Mem: <<< "$out")" = 3 ]'
t "free -m | awk '/^Mem/ { print \$7 }'" '' '[ "$out" -gt 0 ]'
t 'swapon --show' '' '[ -z "$out" ] || has "^NAME +TYPE"'
t "grep -E 'MemAvailable|SwapFree' /proc/meminfo" '' 'has "^MemAvailable: +[0-9]+ kB" "^SwapFree:"'
t 'sync && echo 3 | sudo tee /proc/sys/vm/drop_caches' '' '[ "$out" = 3 ]'

dir lsof; python3 -m http.server 8124 > /dev/null 2>&1 & hp=$!; echo x > held; sleep 300 < held & hold=$!
python3 -c 'import socket, time; s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("127.0.0.1", 8125)); time.sleep(300)' &
sleep 1; python3 -c 'import socket, time; s = socket.create_connection(("127.0.0.1", 8124)); time.sleep(300)' & sleep 1
t 'sudo lsof -i :PORT' 'PORT=8124' 'has "^python3 +$hp .*\(LISTEN\)"'
t 'sudo lsof -t -i :PORT' 'PORT=8124' 'grep -qx "$hp" <<< "$out"'
t 'sudo lsof -i -P -n' '' 'has ":8124 \(LISTEN\)" "127.0.0.1:8125"'
t 'lsof FILE' 'FILE=held' 'has "^sleep +$hold "'
t 'sudo lsof +D DIR' 'DIR=.' 'has "^sleep +$hold .*held"'
t 'sudo lsof -p PID' "PID=$hold" 'has "held$"'
t 'sudo lsof -u USER' "USER=$(whoami)" 'has "^sleep +$hold "'
t 'sudo lsof -c NAME' 'NAME=python3' 'has "\(LISTEN\)"'
t 'sudo lsof -i @HOST' 'HOST=127.0.0.1' 'has "8124.*\(ESTABLISHED\)"'
t 'sudo lsof -i udp' '' 'has ":8125"'
kill $hp $hold; pkill -f 'socket.create_connection|SOCK_DGRAM'

dir lsblk; truncate -s 20M disk.img; mkfs.ext4 -qF disk.img; lp=$(sudo losetup -f --show disk.img); sudo udevadm settle; n=${lp#/dev/}
t 'lsblk' '' 'has "^NAME " "^$n +7:[0-9]+ .*20M"'
t 'lsblk -f' '' 'has "^$n +ext4"'
t 'lsblk -o name,size,type,fstype,mountpoint' '' 'has "^NAME +SIZE +TYPE +FSTYPE +MOUNTPOINT" "^$n +20M loop +ext4"'
t 'lsblk -d' '' 'no "├─|└─" && has "^$n "'
t 'lsblk -p' '' 'has "^$lp "'
t 'lsblk -e 7' '' 'no "^loop"'
t 'lsblk DEVICE' "DEVICE=$lp" '[ "$(wc -l <<< "$out")" = 2 ] && has "^$n "'
t 'lsblk -J' '' 'python3 -c "import json, sys; json.loads(sys.argv[1])" "$out" && has "\"$n\""'
t 'lsblk -m' '' 'has "^NAME +SIZE +OWNER +GROUP +MODE"'
t 'lsblk -S' '' '[ -z "$out" ] || has "^NAME +HCTL"'
sudo losetup -d "$lp"

dir dig; D=DOMAIN=github.com
t 'dig DOMAIN' "$D" 'has "status: NOERROR" "ANSWER SECTION"'
t 'dig +short DOMAIN' "$D" 'has "^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$"'
t 'dig @1.1.1.1 DOMAIN' "$D" 'has "SERVER: 1.1.1.1#53" "status: NOERROR"'
t 'dig -x IP +short' 'IP=1.1.1.1' '[ "$out" = one.one.one.one. ]'
t 'dig DOMAIN mx +short' "$D" 'has "^[0-9]+ [a-z0-9.-]+\.$"'
t 'dig DOMAIN txt +short' "$D" 'has v=spf1'
t 'dig DOMAIN ns +short' "$D" 'has "\.$" && [ "$(wc -l <<< "$out")" -ge 2 ]'
t 'dig DOMAIN aaaa +short' 'DOMAIN=google.com' 'has "^[0-9a-f:]+:[0-9a-f:]+$"'
t 'dig +noall +answer DOMAIN' "$D" 'has "^github.com\.[[:space:]]+[0-9]+[[:space:]]+IN[[:space:]]+A" && no SECTION'
T=60 t 'dig +trace DOMAIN' "$D" 'has "Received .* from" "^github.com\."'

dir crontab; crontab -r 2> /dev/null; printf '#!/bin/sh\nsleep 1; sed -i s/true/date/ "$1"\n' > ed; chmod +x ed; export VISUAL=$PWD/ed EDITOR=$PWD/ed
echo 'Defaults env_keep += "VISUAL EDITOR"' | sudo tee /etc/sudoers.d/bp-editor > /dev/null
t "(crontab -l; echo '*/5 * * * * COMMAND') | crontab -" 'COMMAND=true' 'crontab -l | grep -qxF "*/5 * * * * true"'
t 'crontab -l' '' 'has "^\*/5 \* \* \* \* true$"'
t 'crontab -l > FILE' 'FILE=bak' 'grep -q true bak'
t 'crontab -r' '' '! crontab -l 2> /dev/null'
t 'crontab FILE' 'FILE=bak' 'crontab -l | grep -q true'
t 'crontab -e' '' 'crontab -l | grep -qxF "*/5 * * * * date"'
echo '0 0 * * * true' | sudo crontab -u bp -
t 'sudo crontab -l -u USER' 'USER=bp' '[ "$out" = "0 0 * * * true" ]'
t 'sudo crontab -e -u USER' 'USER=bp' '[ "$(sudo crontab -l -u bp)" = "0 0 * * * date" ]'
t 'ls /etc/cron.d /etc/cron.daily' '' 'has "^/etc/cron.d:" "^/etc/cron.daily:"'
t 'sudo journalctl -u cron --since today' '' 'has "cron|No entries"'
crontab -r; sudo crontab -r -u bp; sudo rm /etc/sudoers.d/bp-editor; unset VISUAL EDITOR

dir ln; echo a > a; echo b > b; mkdir d1 d2 sub sub2; touch sub/x; ln -s d1 ld; ln -s missing broken
t 'ln -s TARGET LINK' 'TARGET=a LINK=l1' '[ "$(readlink l1)" = a ]'
t 'ln -sf TARGET LINK' 'TARGET=b LINK=l1' '[ "$(readlink l1)" = b ]'
t 'ln -sfn TARGET LINK' 'TARGET=d2 LINK=ld' '[ "$(readlink ld)" = d2 ] && [ ! -e d1/d2 ]'
t 'ln -sr TARGET LINK' 'TARGET=sub/x LINK=sub2/y' '[ "$(readlink sub2/y)" = ../sub/x ]'
t 'ln TARGET LINK' 'TARGET=a LINK=h' '[ a -ef h ] && [ "$(stat -c %h a)" = 2 ]'
t 'readlink -f LINK' 'LINK=l1' '[ "$out" = "$PWD/b" ]'
t 'ls -l LINK' 'LINK=l1' 'has "l1 -> b$"'
t 'find DIR -xtype l' 'DIR=.' '[ "$out" = ./broken ]'
t 'unlink LINK' 'LINK=broken' '[ ! -L broken ]'
sudo mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled; sudo touch /etc/nginx/sites-available/bp
t 'sudo ln -s /etc/nginx/sites-available/NAME /etc/nginx/sites-enabled/' 'NAME=bp' '[ "$(readlink /etc/nginx/sites-enabled/bp)" = /etc/nginx/sites-available/bp ]'
sudo rm /etc/nginx/sites-enabled/bp /etc/nginx/sites-available/bp

dir taskset; sleep 300 & k=$!; c=$(nproc)
t 'taskset -c 0 COMMAND' 'COMMAND=nproc' '[ "$out" = 1 ]'
t 'taskset -c 0-3 COMMAND' 'COMMAND=nproc' '[ "$out" = $((c < 4 ? c : 4)) ]'
t 'taskset 0x3 COMMAND' 'COMMAND=nproc' '[ "$out" = $((c < 2 ? c : 2)) ]'
t 'taskset -cp PID' "PID=$k" 'has "pid $k.s current affinity list: 0"'
t 'taskset -p PID' "PID=$k" 'has "current affinity mask: [0-9a-f]+$"'
t 'sudo taskset -cp 2,3 PID' "PID=$k" 'has "new affinity list: 2,3"'
t 'sudo taskset -acp 0-1 PID' "PID=$k" 'has "new affinity list: 0,1|new affinity list: 0-1"'
t 'grep Cpus_allowed_list /proc/PID/status' "PID=$k" 'has "^Cpus_allowed_list:[[:space:]]+0-1$"'
t 'ps -o pid,psr,comm -p PID' "PID=$k" 'has "^ *$k +[0-9]+ sleep$"'
t 'lscpu -e' '' 'has "^ *CPU .*CORE" "^ +0 "'; kill $k

dir tee; printf '#!/bin/sh\necho hi\necho oops >&2\n' > hi; chmod +x hi; C=COMMAND=./hi
t 'COMMAND | tee FILE' "$C FILE=o1" 'has ^hi$ && [ "$(cat o1)" = hi ]'
t 'COMMAND | tee -a FILE' "$C FILE=o1" '[ "$(tr "\n" " " < o1)" = "hi hi " ]'
t 'COMMAND 2>&1 | tee FILE' "$C FILE=o2" 'grep -q oops o2 && grep -q hi o2'
t 'COMMAND | tee FILE1 FILE2' "$C FILE1=o3 FILE2=o4" '[ "$(cat o3)" = hi ] && [ "$(cat o4)" = hi ]'
t "echo 'TEXT' | sudo tee FILE" 'TEXT=hello FILE=/etc/bp-tee' '[ "$out" = hello ] && [ "$(stat -c %U /etc/bp-tee)" = root ]'
t "echo 'TEXT' | sudo tee -a FILE" 'TEXT=again FILE=/etc/bp-tee' '[ "$(sudo tail -1 /etc/bp-tee)" = again ]'
t "echo 'TEXT' | sudo tee FILE > /dev/null" 'TEXT=quiet FILE=/etc/bp-tee' '[ -z "$out" ] && [ "$(sudo cat /etc/bp-tee)" = quiet ]'; sudo rm /etc/bp-tee
t "COMMAND | tee FILE | grep 'PATTERN'" "$C FILE=o5 PATTERN=nomatch" 'no ^hi$ && [ "$(cat o5)" = hi ]'
t 'COMMAND | tee "FILE-$(date +%F).log"' "$C FILE=run" '[ "$(cat run-$(date +%F).log)" = hi ]'
t 'COMMAND | tee /dev/stderr | wc -l' "$C" 'has ^hi$ ^1$'

dir tmux; printf '#!/bin/sh\ntouch %s/sent\n' "$PWD" > mk; chmod +x mk; on() { tmux has-session -t "$1" 2> /dev/null; }
t "tmux new -d -s NAME 'COMMAND'" 'NAME=bpa COMMAND=bash' 'on bpa'
t 'tmux ls' '' 'has "^bpa: 1 windows"'
t "tmux send-keys -t NAME 'COMMAND' Enter" "NAME=bpa COMMAND=$PWD/mk" 'sleep 1; [ -e sent ]'
t 'tmux capture-pane -p -t NAME' 'NAME=bpa' 'has "/mk$"'
t 'tmux split-window -h -t NAME' 'NAME=bpa' '[ "$(tmux list-panes -t bpa | wc -l)" = 2 ]'
tmux set -g default-command 'sleep 300' # script sends Ctrl+D when its input ends: a shell would exit
PTY=1 T=3 t 'tmux new -s NAME' 'NAME=bpc' 'on bpc'
PTY=1 T=3 t 'tmux new -A -s NAME' 'NAME=bpc' 'on bpc && no "duplicate session"'
PTY=1 T=3 t 'tmux attach -t NAME' 'NAME=bpc' 'no "can.t find|no sessions|not a terminal"'
t 'tmux kill-session -t NAME' 'NAME=bpa' '! on bpa && on bpc'
t 'tmux kill-server' '' '! tmux ls 2> /dev/null'

dir vim; seq 10 > n; echo hello > h; echo left > l; echo right > r; printf '#!/bin/sh\necho piped\n' > p; chmod +x p
v() { IN=$1 PTY=1 T=10 t "${@:2}"; }
v 'ihello\033:wq\n' 'vim FILE' 'FILE=new' '[ "$(cat new)" = hello ]'
v 'dd:wq\n' 'vim +NUMBER FILE' 'NUMBER=3 FILE=n' '! grep -qx 3 n && [ "$(wc -l < n)" = 9 ]'
v 'dd:wq\n' 'vim +/PATTERN FILE' 'PATTERN=7 FILE=n' '! grep -qx 7 n && [ "$(wc -l < n)" = 8 ]'
v 'dd:w\n:q!\n' 'vim -R FILE' 'FILE=h' 'has readonly && [ "$(cat h)" = hello ]'
v ':qa\n' 'vim -O FILE1 FILE2' 'FILE1=l FILE2=r' 'has left right'
v ':qa\n' 'vim -p FILE1 FILE2' 'FILE1=l FILE2=r' 'has left " r "'
v '' "vim -c '%s/OLD/NEW/ge | wq' FILE" 'OLD=hello NEW=bye FILE=h' '[ "$(cat h)" = bye ]'
v ':q!\n' 'COMMAND | vim -' 'COMMAND=./p' 'has piped'
v ':q\n' 'vim --clean FILE' 'FILE=l' 'has left'
tmux new -d -s bpv "vim $PWD/rf"; sleep 1; tmux send-keys -t bpv 'irecovered' Escape; sleep 6; tmux kill-session -t bpv; sleep 1
v '\n:wq\n' 'vim -r FILE' 'FILE=rf' '[ "$(cat rf)" = recovered ]'; rm -f .rf.sw?

dir vimdiff; printf 'a\nb\nc\n' > f1; printf 'a\nB\nc\n' > f2; printf 'a\nb\nC\n' > f3; printf 'a  b\n' > w1; printf 'a b\n' > w2
printf '#!/bin/sh\necho one\n' > c1; printf '#!/bin/sh\necho two\n' > c2; chmod +x c1 c2
d() { IN=${IN:-':qa!\n'} PTY=1 T=10 t "$@"; }
d 'vimdiff FILE1 FILE2' 'FILE1=f1 FILE2=f2' 'has "\"f1" "\"f2" "\[7m[|]"'
d 'vimdiff FILE1 FILE2 FILE3' 'FILE1=f1 FILE2=f2 FILE3=f3' 'has "\"f3" "\[7m[|]"'
d 'vimdiff -o FILE1 FILE2' 'FILE1=f1 FILE2=f2' 'has "\"f2" && no "\[7m[|]"'
d "vimdiff -c 'set diffopt+=iwhite' FILE1 FILE2" 'FILE1=w1 FILE2=w2' 'has w1 w2 && no "E[0-9]+:"'
pane() { fill "$1" "$2"; tmux new -d -s bpd -x 200 -y 40 "bash -c $(printf %q "$cmd")"; sleep 2; out=$(tmux capture-pane -p -t bpd); tmux kill-session -t bpd; verify "$1" "$3"; }
pane 'vimdiff <(COMMAND1) <(COMMAND2)' "COMMAND1=$PWD/c1 COMMAND2=$PWD/c2" 'has "one +[|│] *two"'
echo local > x.txt; sudo -u bp sh -c 'echo remote > ~/x.txt'
# netrw in Ubuntu's vim 9.1 rejects host names longer than 2 characters (a broken {,62} in its pattern): use an IP
IN='\n:qa!\n' d 'vimdiff FILE scp://USER@HOST/FILE' 'FILE=x.txt USER=bp HOST=127.0.0.1' "has \"scp -q 'bp@127.0.0.1:x.txt'\" '1L, 7B'"
git init -q g; cd g; echo 1 > f; git add f; git commit -qm 1; echo 2 > f
t 'git config --global diff.tool vimdiff' '' '[ "$(git config --global diff.tool)" = vimdiff ]'
d 'git difftool -y' '' 'has "^ *1 .*2|1 +.*2"'
t 'git config --global merge.tool vimdiff' '' '[ "$(git config --global merge.tool)" = vimdiff ]'
git commit -qam 2; git switch -qc other HEAD~1; echo 3 > f; git commit -qam 3; git merge -q main > /dev/null 2>&1
IN='\n:qa!\nn\n' d 'git mergetool' '' 'has "Merging:" "f"'; git merge --abort; cd ..

dir cron; printf '#!/bin/sh\ntouch /tmp/bp-cron-ran\n' > job; chmod +x job; c() { [ "$(cat "/etc/cron.d/$1")" = "$2" ]; }
t 'sudo systemctl status cron' '' 'has "active \(running\)"'
t 'cat /etc/crontab' '' 'has "run-parts.*/etc/cron.daily"'
t "echo '0 3 * * * root COMMAND' | sudo tee /etc/cron.d/NAME" 'COMMAND=true NAME=bp1' 'c bp1 "0 3 * * * root true"'
t "echo '@reboot root COMMAND' | sudo tee /etc/cron.d/NAME" 'COMMAND=true NAME=bp2' 'c bp2 "@reboot root true"'
t "echo '*/5 * * * * root COMMAND >> /var/log/NAME.log 2>&1' | sudo tee /etc/cron.d/NAME" 'COMMAND=true NAME=bp3' 'c bp3 "*/5 * * * * root true >> /var/log/bp3.log 2>&1"'
t 'sudo install -m 755 FILE /etc/cron.daily/NAME' 'FILE=job NAME=bpjob' '[ "$(stat -c %a:%U /etc/cron.daily/bpjob)" = 755:root ]'
t 'run-parts --test /etc/cron.daily' '' 'has "^/etc/cron.daily/bpjob$"'
T=300 t 'sudo run-parts -v /etc/cron.daily' '' '[ -e /tmp/bp-cron-ran ]'
live 'sudo journalctl -u cron -f' '' 'has cron'
t 'sudo systemctl list-timers' '' 'has "timers listed"'
sudo rm -f /etc/cron.d/bp1 /etc/cron.d/bp2 /etc/cron.d/bp3 /etc/cron.daily/bpjob /tmp/bp-cron-ran

dir sysctl
t 'grep -i huge /proc/meminfo' '' 'has "^HugePages_Total:" "^Hugepagesize:"'
t 'sysctl vm.nr_hugepages' '' 'has "^vm.nr_hugepages = [0-9]+$"'
t 'sudo sysctl -w vm.nr_hugepages=NUMBER' 'NUMBER=4' '[ "$out" = "vm.nr_hugepages = 4" ]'
t "echo 'vm.nr_hugepages = NUMBER' | sudo tee /etc/sysctl.d/90-hugepages.conf && sudo sysctl --system" 'NUMBER=2' 'has "90-hugepages.conf" && [ "$(sysctl -n vm.nr_hugepages)" -le 2 ]'; sudo rm /etc/sysctl.d/90-hugepages.conf
t 'echo NUMBER | sudo tee /sys/kernel/mm/hugepages/hugepages-1048576kB/nr_hugepages' 'NUMBER=0' '[ "$out" = 0 ]'
t 'grep -H . /sys/devices/system/node/node*/hugepages/hugepages-2048kB/nr_hugepages' '' 'has "node0/.*:[0-9]+$"'
t 'sudo mkdir -p /mnt/huge && sudo mount -t hugetlbfs none /mnt/huge' '' 'findmnt -t hugetlbfs /mnt/huge > /dev/null'; sudo umount /mnt/huge
t 'cat /sys/kernel/mm/transparent_hugepage/enabled' '' 'has "\[(always|madvise|never)\]"'
t 'echo madvise | sudo tee /sys/kernel/mm/transparent_hugepage/enabled' '' '[ "$out" = madvise ] && grep -q "\[madvise\]" /sys/kernel/mm/transparent_hugepage/enabled'
t 'sysctl -a | grep huge' '' 'has "^vm.nr_hugepages = "'; sudo sysctl -qw vm.nr_hugepages=0

missed=$(awk -F'\t' 'NF == 3 && $1 !~ /^(awk|sed|top|pgrep|ifconfig|ping)$/ { print $2 }' "$HERE/../data/commands.tsv" | grep -vxFf <(printf %s "$TESTED"))
[ -z "$missed" ] || { FAILED=1; echo "::error::never tested: $missed"; }
[ $FAILED = 0 ] && echo 'ALL OK: commands'; exit $FAILED
