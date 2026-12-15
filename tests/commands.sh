# Runs data-file commands for real. ONLY on a throwaway machine such as a GitHub runner: it uses sudo and changes the system.
[ "$CI" = true ] || { echo 'Refusing to run outside CI'; exit 1; }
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
t 'git push' '' '[ "$(git -C ../r.git log -1 --format=%s main)" = second ]'
cd ../two; echo z > z; git add z; git commit -qm mine; t 'git pull --rebase' '' '[ "$(git log --format=%s | head -2 | tr "\n" " ")" = "mine second " ]'
t 'git switch -c BRANCH' 'BRANCH=feat' '[ "$(git branch --show-current)" = feat ]'
t 'git log --oneline --graph --all' '' 'has "^\* .*mine" second'
echo more >> z; t 'git stash' '' '[ -z "$(git status --porcelain)" ] && git stash pop -q && grep -q more z'
git checkout -q z; t 'git reset --soft HEAD~1' '' '[ "$(git log -1 --format=%s)" = second ] && [ "$(git diff --cached --name-only)" = z ]'
git commit -qm mine; export GIT_EDITOR=true
echo bad >> f; t 'git restore FILE' 'FILE=f' '[ -z "$(git status --porcelain)" ]'
echo bp-needle >> f; git add f; t 'git diff --staged' '' 'has "^\+bp-needle"'
t 'git restore --staged FILE' 'FILE=f' '[ "$(git status --porcelain)" = " M f" ]'
git add f; t 'git commit --amend --no-edit' '' '[ "$(git log -1 --format=%s)" = mine ] && [ -z "$(git status --porcelain)" ] && git show HEAD | grep -q bp-needle'
t "git commit --amend -m 'MESSAGE'" 'MESSAGE=renamed' '[ "$(git log -1 --format=%s)" = renamed ]'
t 'git log -p FILE' 'FILE=f' 'has "^\+bp-needle" "^\+2"'
t "git log -S 'TEXT' --oneline" 'TEXT=bp-needle' '[ "$(wc -l <<< "$out")" = 1 ] && has renamed'
t "git log --author='NAME' --oneline" 'NAME=bp' 'has renamed second'
seq 25 > nums; git add nums; git commit -qm nums
t 'git blame -L 10,20 FILE' 'FILE=nums' '[ "$(wc -l <<< "$out")" = 11 ] && has " 10\) 10$" " 20\) 20$"'
t 'git show COMMIT --stat' 'COMMIT=HEAD' 'has "nums \| 25"'
git switch -q main; t 'git switch -' '' '[ "$(git branch --show-current)" = feat ]'
t 'git branch -vv' '' 'has "main .*\[origin/main" "^\* feat"'
git branch merged; t 'git branch -d BRANCH' 'BRANCH=merged' '! git rev-parse -q --verify merged'
git push -q origin feat 2> /dev/null; t 'git push origin --delete BRANCH' 'BRANCH=feat' '! git -C ../r.git rev-parse -q --verify feat'
git -C ../one push -q origin main:gone 2> /dev/null; git fetch -q; git -C ../one push -q origin --delete gone 2> /dev/null
t 'git fetch --prune' '' '! git rev-parse -q --verify origin/gone'
git switch -qc side main; echo c > cp; git add cp; git commit -qm picked; git switch -q feat
t 'git cherry-pick COMMIT' 'COMMIT=side' '[ -f cp ] && [ "$(git log -1 --format=%s)" = picked ]'
t 'git revert COMMIT' 'COMMIT=HEAD' '[ ! -e cp ] && git log -1 --format=%s | grep -q "^Revert \"picked\""'
t 'git reflog' '' 'has "HEAD@\{1\}: cherry-pick: picked"'
echo x >> f; git stash -q; t 'git stash list' '' 'has "^stash@\{0\}"'
mkdir junk; touch junk/a u.tmp; t 'git clean -fd' '' '[ ! -e junk ] && [ ! -e u.tmp ] && [ -f f ]'

dir grep; printf '# comment\nhello world\n\nHELLO again\nhelloworld\ntoken=s3cret\nphone 555-1234\nbye\na.b\naxb\n' > t; printf 'bye\nphone\n' > pats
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
t "grep -n 'PATTERN' FILE" 'PATTERN=bye FILE=t' '[ "$out" = 8:bye ]'
t "grep -A 3 'PATTERN' FILE" 'PATTERN=HELLO FILE=t' '[ "$(wc -l <<< "$out")" = 4 ] && has ^phone'
t "grep -B 3 'PATTERN' FILE" 'PATTERN=bye FILE=t' '[ "$(wc -l <<< "$out")" = 4 ] && has ^helloworld'
t "grep -F 'TEXT' FILE" 'TEXT=a.b FILE=t' '[ "$out" = a.b ]'
t "grep -x 'TEXT' FILE" 'TEXT=bye FILE=t' '[ "$out" = bye ]'
t "grep -L 'PATTERN' FILE..." 'PATTERN=needle FILE...=src/*' '[ "$out" = src/none.txt ]'
t "grep -m 1 'PATTERN' FILE" 'PATTERN=hello FILE=t' '[ "$out" = "hello world" ]'
t "grep -q 'PATTERN' FILE && echo found" 'PATTERN=hello FILE=t' '[ "$out" = found ]'
t "grep -s 'PATTERN' FILE..." 'PATTERN=needle FILE...={src/a.txt,missing}' '[ "$out" = src/a.txt:needle ]'
t "grep -h 'PATTERN' FILE..." 'PATTERN=needle FILE...=src/*.txt' '[ "$out" = needle ]'
t "grep -e 'PATTERN1' -e 'PATTERN2' FILE" 'PATTERN1=bye PATTERN2=phone FILE=t' '[ "$(wc -l <<< "$out")" = 2 ]'
t 'grep -f PATTERNS_FILE FILE' 'PATTERNS_FILE=pats FILE=t' '[ "$(wc -l <<< "$out")" = 2 ]'
t "grep -P '\\d{3}-\\d{4}' FILE" 'FILE=t' '[ "$out" = "phone 555-1234" ]'
t "grep -oP '(?<=KEY=)\\S+' FILE" 'KEY=token FILE=t' '[ "$out" = s3cret ]'
t "grep -rn --exclude-dir=node_modules 'PATTERN' DIR" 'PATTERN=needle DIR=.' 'has src/a.txt && no node_modules'
t "grep -rI 'PATTERN' DIR" 'PATTERN=needle DIR=src' 'has src/a.txt && no bin.dat'
t "grep -v '^#' FILE | grep -v '^\$'" 'FILE=t' 'has ^bye && no "^#" && no "^$"'
t "grep -c '' FILE" 'FILE=t' '[ "$out" = 10 ]'
t "grep -z 'PATTERN' FILE" 'PATTERN=world FILE=t' 'has "^# comment" bye'
t "grep --color=always 'PATTERN' FILE | less -R" 'PATTERN=bye FILE=t' 'has "\[01;31m.*bye"'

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
t 'ps -o pid,ppid,user,%cpu,%mem,etime,args -p PID' "PID=$sp" 'has "%CPU" "sleep 300"'
t 'ps -eo pid,user,%mem,rss,comm --sort=-rss | head' '' 'has RSS && [ "$(wc -l <<< "$out")" = 10 ]'
t 'ps -eo pid,etime,comm --sort=-etime | head' '' 'has ELAPSED'
t 'ps -o ppid= -p PID' "PID=$sp" '[ $out = $$ ]'
t 'ps -o lstart= -p PID' "PID=$sp" 'has "20[0-9][0-9]$"'
t 'ps -o etimes= -p PID' "PID=$sp" '[ $out -ge 0 ]'
t 'ps -o args= -p PID' "PID=$sp" '[ "$out" = "sleep 300" ]'
t 'ps --ppid PID' "PID=$$" 'has sleep'
t 'ps -u USER -o pid,%cpu,%mem,args' "USER=$(whoami)" 'has "sleep 300"'
t 'ps -U root -u root u' '' 'has "^root" && no "^runner"'
t 'ps -eLf' '' 'has LWP'
t 'ps -eo nlwp,pid,comm --sort=-nlwp | head' '' 'has NLWP'
t "ps -eo stat,pid,comm | grep '^D'" '' 'no "^[^D]"'
t 'ps -eo pid,ni,comm --sort=ni' '' 'has NI'
t 'ps -eo pid,tty,comm | grep pts' '' 'has "pts/[0-9]+ +sleep"'
t 'ps -p PID > /dev/null && echo running' "PID=$sp" '[ "$out" = running ]'
t 'ps -eo psr,pid,comm' '' 'has PSR'
t 'ps -eo pid,wchan:20,comm' '' 'has WCHAN'
t "ps aux | grep -i 'NAME' | grep -v grep" 'NAME=bpsleeper' 'has "bpsleeper 300" && [ "$(wc -l <<< "$out")" = 1 ]'
t 'ps -e --no-headers | wc -l' '' '[ "$out" -gt 5 ]'

dir htop; export TERM=xterm-256color LINES=300 COLUMNS=200; python3 -c 'import time; time.sleep(300)' &
ht() { PTY=1 T=3 t "$1" "$2" "drawn && ${3:-true}"; }; drawn() { has "Load average" && no "unrecognized|invalid|Error"; }
ht 'htop' ''; ht 'htop -t' ''; ht 'htop -u USER' "USER=$(whoami)" 'has sleep'
ht 'htop -p PID1,PID2' "PID1=$sp PID2=$$" 'has sleep && no bpsleeper'
ht 'htop -s PERCENT_MEM' ''; ht 'htop -s PERCENT_CPU' ''; ht 'htop -F NAME' 'NAME=bpsleeper' 'has bpsleeper'
ht 'htop -d 10' ''; ht 'htop --readonly' ''; ht 'htop -C' ''; ht 'htop -u "$(whoami)"' '' 'has sleep'
ht 'htop -M' ''; ht 'htop -n 10' ''; ht 'htop -t -u USER' "USER=$(whoami)" 'has sleep'
ht 'htop -s PERCENT_MEM -t' ''; ht 'htop -d 50' ''; ht 'htop -s PERCENT_CPU -d 5' ''; ht 'htop --tree --readonly' ''
ht 'htop -u www-data' '' 'no sleep'; ht 'htop -F python -t' '' 'has python3'; ht 'htop -u root' ''
ht 'htop -p $(pgrep -d, NAME)' 'NAME=sleep' 'has sleep'; ht 'htop -p $$' '' 'has htop'
ht 'htop --no-color' ''; ht 'htop --no-mouse -t' ''; ht 'sudo htop' ''; ht 'htop --highlight-changes=5' ''
t 'htop --help' '' 'has -- --readonly'; t 'htop --version' '' 'has "^htop [0-9]"'; t 'htop --sort-key help' '' 'has PERCENT_CPU'

dir iperf; unset LINES COLUMNS; H=HOST=localhost
live 'iperf3 -s' '' 'ss -tln | grep -q :5201'
live 'iperf3 -s -p 5202' '' 'ss -tln | grep -q :5202'
live 'iperf3 -s -B IP' 'IP=127.0.0.1' 'ss -tln | grep -q 127.0.0.1:5201'
live 'iperf3 -s --logfile FILE' 'FILE=s.log' 'ss -tln | grep -q :5201 && [ -e s.log ]'
(sleep 1; iperf3 -c localhost -t 1 > /dev/null) & live 'iperf3 -s -1' '' 'has receiver'
t 'iperf3 -s -D' '' 'sleep 1; ss -tln | grep -q :5201'; iperf3 -s -D -p 5202; sleep 1
t 'iperf3 -c HOST' "$H" 'has sender receiver'
t 'iperf3 -c HOST -R' "$H" 'has "Reverse mode" receiver'
t 'iperf3 -c HOST --bidir' "$H" 'has RX-C TX-C'
t 'iperf3 -c HOST -P 4' "$H" 'has "\[SUM\].*receiver"'
T=60 t 'iperf3 -c HOST -t 30' "$H" 'has "0.00-30.0"'
t 'iperf3 -c HOST -u -b 100M' "$H" 'has Jitter'
t 'iperf3 -c HOST -p 5202' "$H" 'has "port 5202" receiver'
t 'iperf3 -c HOST -J > result.json' "$H" 'python3 -c "import json; json.load(open(\"result.json\"))"'
t 'iperf3 -c HOST -4' "$H" 'has "local 127.0.0.1" receiver'
t 'iperf3 -c HOST -6' "$H" 'has "local ::1" receiver'
t 'iperf3 -c HOST -i 5' "$H" 'has "5\.[0-9]+-10\.[0-9]+ +sec" && [ "$(grep -c "^\[  5\] .*sec" <<< "$out")" = 4 ]'
t 'iperf3 -c HOST -n 1G' "$H" 'has "GBytes.*sender"'
T=30 t 'iperf3 -c HOST -O 3' "$H" 'has omitted'
t 'iperf3 -c HOST -f M' "$H" 'has MBytes/sec'
t 'iperf3 -c HOST -w 128K' "$H" 'has receiver && no error'
t 'iperf3 -c HOST -M 1400' "$H" 'has receiver'
t 'iperf3 -c HOST -u -b 0' "$H" 'has Jitter'
t 'iperf3 -c HOST -u -b 10M -l 1400' "$H" 'has Jitter'
t 'iperf3 -c HOST -b 50M' "$H" 'has "(49|50)\.[0-9] Mbits/sec.*sender"'
t 'iperf3 -c HOST -B IP' "HOST=127.0.0.1 IP=127.0.0.1" 'has "local 127.0.0.1" receiver'
t 'iperf3 -c HOST -Z' "$H" 'has receiver'
t 'iperf3 -c HOST -V' "$H" 'has "CPU Utilization"'
t 'iperf3 -c HOST --get-server-output' "$H" 'has "Server output"'
T=60 t 'iperf3 -c HOST -R -P 4 -t 30' "$H" 'has "Reverse mode" "\[SUM\].*receiver"'
pkill iperf3

dir ip; up() { ip link show bp0 | grep -q ',UP[,>]'; }; gw=$(ip route show default | awk '{ print $3; exit }')
t 'sudo ip link add NAME type dummy' 'NAME=bp0' 'ip link show bp0'
t 'sudo ip link set IFACE up' 'IFACE=bp0' 'up'
t 'sudo ip addr add IP/24 dev IFACE' 'IP=10.99.0.1 IFACE=bp0' 'ip a show bp0 | grep -q 10.99.0.1/24'
sudo sysctl -qw net.ipv6.conf.bp0.disable_ipv6=0; sudo ip -6 addr add fd00::1/64 dev bp0
t 'ip -br a' '' 'has "^lo +UNKNOWN +127.0.0.1" "^bp0 .*10.99.0.1/24"'
t 'ip a show dev IFACE' 'IFACE=bp0' 'has 10.99.0.1/24 && no 127.0.0.1'
t 'ip -br link' '' 'has "^lo +UNKNOWN" "^bp0 "'
t 'ip -4 a' '' 'has "inet 10.99.0.1" && no inet6'
t 'ip -6 a' '' 'has "inet6 fd00::1" && no "inet "'
t 'ip -s link show IFACE' 'IFACE=lo' 'has "RX:" "TX:"'
t 'ip -c a' '' 'cat -v <<< "$out" | grep -q "\^\["'
t 'ip -j a' '' 'python3 -c "import json, sys; json.load(sys.stdin)" <<< "$out"'
t 'ip route' '' 'has "^default via" "10.99.0.0/24 dev bp0"'
t 'ip route show default' '' 'has "^default via $gw" && no bp0'
t 'sudo ip route add NETWORK/24 via GATEWAY' 'NETWORK=10.98.0.0 GATEWAY=10.99.0.2' 'ip route | grep -q "10.98.0.0/24 via 10.99.0.2"'
t 'ip route get IP' 'IP=10.98.0.5' 'has "via 10.99.0.2 dev bp0"'
t 'sudo ip route del NETWORK/24' 'NETWORK=10.98.0.0' '! ip route | grep -q 10.98.0.0'
t 'ip -6 route' '' 'has "fd00::/64 dev bp0"'
sudo ip neigh replace 10.99.0.9 lladdr 02:00:00:00:00:09 dev bp0 nud stale
t 'ip neigh' '' 'has "10.99.0.9 dev bp0 lladdr 02:00:00:00:00:09"'
t 'sudo ip neigh flush dev IFACE' 'IFACE=bp0' '! ip neigh show dev bp0 | grep -q 10.99.0.9'
t 'sudo ip link set IFACE mtu 1400' 'IFACE=bp0' 'ip link show bp0 | grep -q "mtu 1400"'
sudo ip link add bpbr0 type bridge; t 'ip link show type bridge' '' 'has bpbr0 && no " bp0:"'
t 'sudo ip link del NAME' 'NAME=bpbr0' '! ip link show bpbr0 2> /dev/null'
t 'ip maddr' '' 'has "224.0.0.1"'
t 'sudo ip addr del IP/24 dev IFACE' 'IP=10.99.0.1 IFACE=bp0' '! ip a show bp0 | grep -q 10.99.0.1'
sudo ip addr add 10.99.1.1/24 dev bp0; t 'sudo ip addr flush dev IFACE' 'IFACE=bp0' '! ip a show bp0 | grep -q "inet "'
t 'sudo ip link set IFACE down' 'IFACE=bp0' '! up'
(sleep 1; sudo ip link set bp0 up) & live 'ip monitor' '' 'has bp0'
sudo ip netns add bpns; t 'ip netns list' '' 'has ^bpns'
t 'sudo ip netns exec NAME ip a' 'NAME=bpns' 'has "lo:" && no bp0'
t 'sudo ip route replace default via GATEWAY' "GATEWAY=$gw" 'ip route show default | grep -q "via $gw" && curl -sI https://github.com > /dev/null'
sudo ip netns del bpns; sudo ip link del bp0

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
t 'apt policy PACKAGE' "$P" 'has "Candidate:"'
t 'apt-cache madison PACKAGE' "$P" 'has "hello \|"'
t 'apt depends PACKAGE' "$P" 'has "Depends: libc6"'
t 'apt rdepends PACKAGE' "$P" 'has "^hello" "Reverse Depends"'
T=60 t 'apt changelog PACKAGE' "$P" 'has "^hello \("'
IN='y\n' T=120 t 'sudo apt install PACKAGE' "$P" 'command -v hello > /dev/null'
t 'dpkg -L PACKAGE' "$P" 'has ^/usr/bin/hello$'
t 'dpkg -S FILE' 'FILE=/usr/bin/hello' 'has "^hello: /usr/bin/hello$"'
t 'apt list --installed' '' 'has ^hello/'
t 'apt list --installed | grep KEYWORD' 'KEYWORD=hello' 'has ^hello/'
t 'apt-mark showmanual' '' 'has ^hello$'
t 'sudo apt-mark hold PACKAGE' "$P" 'apt-mark showhold | grep -qx hello'; sudo apt-mark unhold hello > /dev/null
T=120 t 'sudo apt install --reinstall PACKAGE' "$P" 'has "1 reinstalled|Reinstalling: 1"'
T=120 t 'sudo apt install --only-upgrade PACKAGE' "$P" 'has "hello is already the newest version"'
v=$(apt-cache policy hello | awk '/Candidate/ { print $2 }'); T=120 t 'sudo apt install PACKAGE=VERSION' "$P VERSION=$v" 'has "hello is already the newest version"'
IN='y\n' T=120 t 'sudo apt remove PACKAGE' "$P" '! command -v hello'
T=120 t 'sudo apt install -y PACKAGE' "$P" 'command -v hello > /dev/null'
IN='y\n' T=120 t 'sudo apt purge PACKAGE' "$P" '! dpkg -s hello > /dev/null 2>&1'
T=120 t 'sudo apt install --no-install-recommends PACKAGE' "$P" 'command -v hello > /dev/null'
sudo apt-get remove -qy hello > /dev/null; apt-get download -q hello > /dev/null 2>&1; mv hello_*.deb hello.deb
T=120 t 'sudo apt install ./FILE.deb' 'FILE=hello' 'command -v hello > /dev/null'
IN='y\n' T=300 t 'sudo apt autoremove' '' 'has "upgraded|Upgrading"'
t 'apt list --upgradable' '' 'has ^Listing'
hold hold
T=120 t 'sudo apt upgrade' '' 'has "0 upgraded|Upgrading: 0"'
T=120 t 'sudo apt full-upgrade' '' 'has "0 upgraded|Upgrading: 0"'
T=300 t 'sudo apt update && sudo apt upgrade -y' '' 'has "Reading package lists" "0 upgraded|Upgrading: 0"'
hold unhold
T=120 t 'sudo apt --fix-broken install' '' 'has "upgraded|Upgrading"'
t 'sudo apt clean' '' '! ls /var/cache/apt/archives/*.deb 2> /dev/null'

dir ufw; added() { sudo ufw show added | grep -qF -- "$1"; }; ok='has "Rule(s)? (added|updated)|Skipping"'
printf '[Nginx Full]\ntitle=Nginx\ndescription=HTTP and HTTPS\nports=80,443/tcp\n' | sudo tee /etc/ufw/applications.d/bp-nginx > /dev/null
t 'sudo ufw allow 22/tcp' '' 'added "ufw allow 22/tcp"'
t 'sudo ufw allow ssh' '' "$ok"
t 'sudo ufw app list' '' 'has OpenSSH "Nginx Full"'
t 'sudo ufw app info PROFILE' 'PROFILE=OpenSSH' 'has 22/tcp'
t "sudo ufw allow 'Nginx Full'" '' 'added "Nginx Full"'
t 'sudo ufw allow 80,443/tcp' '' 'added "ufw allow 80,443/tcp"'
t 'sudo ufw allow 6000:6007/tcp' '' 'added "ufw allow 6000:6007/tcp"'
t 'sudo ufw allow from IP/24' 'IP=10.97.0.0' 'added "ufw allow from 10.97.0.0/24"'
t 'sudo ufw allow from IP to any port PORT proto tcp' 'IP=10.97.0.5 PORT=8080' 'added "allow from 10.97.0.5 to any port 8080 proto tcp"'
t 'sudo ufw deny PORT' 'PORT=8081' 'added "ufw deny 8081"'
t 'sudo ufw reject PORT' 'PORT=8082' 'added "ufw reject 8082"'
sudo ufw allow 8083 > /dev/null; t 'sudo ufw delete allow PORT' 'PORT=8083' '! added "allow 8083"'
t 'sudo ufw allow in on IFACE to any port PORT' 'IFACE=lo PORT=8084' 'added "allow in on lo to any port 8084"'
t 'sudo ufw limit 22/tcp' '' 'added "ufw limit 22/tcp"'
t 'sudo ufw prepend deny from IP' 'IP=10.97.0.9' 'added "ufw deny from 10.97.0.9"'
t 'sudo ufw insert 1 deny from IP' 'IP=10.97.0.10' 'added "ufw deny from 10.97.0.10"'
t 'sudo ufw --dry-run allow PORT' 'PORT=8085' 'has 8085 && ! added 8085'
t 'sudo ufw show added' '' 'has "ufw limit 22/tcp" "ufw deny 8081"'
t 'sudo ufw default deny outgoing' '' "has \"outgoing policy changed to 'deny'\""
t 'sudo ufw default allow outgoing' '' "has \"outgoing policy changed to 'allow'\""
t 'sudo ufw default deny incoming' '' "has \"incoming policy changed to 'deny'\""
t 'sudo ufw logging on' '' 'has "Logging enabled"'
IN='y\n' t 'sudo ufw enable' '' 'sudo ufw status | grep -q "Status: active"'
t 'sudo ufw status verbose' '' 'has "Status: active" "deny \(incoming\), allow \(outgoing\)"'
t 'sudo ufw status numbered' '' 'has "^\[ 1\] .*10.97.0.10"'
IN='y\n' t 'sudo ufw delete NUMBER' 'NUMBER=1' '! sudo ufw status | grep -q 10.97.0.10'
t 'sudo ufw show listening' '' 'has "tcp"'
t 'sudo ufw reload' '' 'has "Firewall reloaded"'
t 'sudo ufw disable' '' 'has "stopped and disabled"'
IN='y\n' t 'sudo ufw reset' '' '! added 22/tcp'

for tool in find ss systemctl journalctl tar ssh curl df du chmod git grep ps htop iperf3 ip docker apt ufw; do
  missed=$(awk -F'\t' -v t=$tool 'NF == 3 && $1 == t { print $2 }' "$HERE/../data/commands.tsv" | grep -vxFf <(printf %s "$TESTED"))
  [ -z "$missed" ] || { FAILED=1; echo "::error::never tested: $missed"; }
done
[ $FAILED = 0 ] && echo 'ALL OK: commands'; exit $FAILED
