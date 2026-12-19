VERDICT: The rows that exist are mostly correct and safe, but search fails on plain-English queries, and kill, tail -f, chown, rsync and git clone are missing while htop and iperf3 get 30 rows each, so it can't replace Ctrl+R on a real Ubuntu box yet.
SEARCH-MISS who is on port 80 | sudo ss -tlnp 'sport = :PORT' (0 hits: every word must match, so "is", "on", "my" and "80" sink the query; ignore stopwords and terms that match no row)
MISSING-TOOL tail | following a log is the most common thing an admin types | tail -f FILE ; tail -n 100 FILE ; tail -F /var/log/syslog
MISSING-CMD git | git switch BRANCH | Switch to an existing branch | daily task; only `switch -c` and `switch -` exist, and "change branch" or "checkout" finds nothing
MISSING-TOOL kill | "kill process" only finds htop | kill PID ; kill -9 PID ; pkill -f 'PATTERN'
MISSING-CMD git | git push -u origin HEAD | Push a new branch and set its upstream | the first push of every branch fails without it
MISSING-CMD git | git clone URL | Copy a repository | done before any other git command
MISSING-TOOL free | "free memory" and "ram" find nothing useful | free -h ; free -h -s 2 ; grep -E 'MemAvailable|SwapTotal' /proc/meminfo
MISSING-TOOL chown | "change owner" finds nothing, yet it is the fix for half of all permission errors | sudo chown USER:GROUP FILE ; sudo chown -R USER:GROUP DIR ; sudo chown --reference=FILE1 FILE2
MISSING-TOOL rsync | copying files between hosts is daily work; "copy file to server" finds nothing | rsync -avP SRC USER@HOST:DIR ; rsync -avn --delete SRC/ DST/ ; rsync -avz -e 'ssh -p PORT' SRC USER@HOST:DIR
MISSING-CMD journalctl | sudo journalctl -xeu SERVICE | Show a failed service's latest logs, explained | the exact command systemctl prints when a start fails
SEARCH-MISS restart nginx | sudo systemctl restart SERVICE (0 hits: placeholder rows never match a real name; let a term that matches nothing fall back to rows with a placeholder)
SEARCH-MISS update packages | sudo apt update (only `apt list --upgradable` matches, because line 139 says "package lists")
MISSING-CMD git | git reset --hard origin/BRANCH | Throw away local commits and match the remote | "discard all changes" finds nothing
MISSING-CMD ssh | ssh-keygen -R HOST | Forget a host's old key | the fix for "REMOTE HOST IDENTIFICATION HAS CHANGED" after every rebuild
MISSING-TOOL ln | symlinks for configs, nginx sites-enabled and binaries | ln -s TARGET LINK ; ln -sfn TARGET LINK ; readlink -f LINK
MISSING-TOOL lsof | which process holds a file, port or deleted log that still uses disk space | sudo lsof -i :PORT ; sudo lsof +L1 ; lsof +D DIR
MISSING-TOOL crontab | scheduled jobs; "cron job" finds nothing | crontab -e ; crontab -l ; sudo crontab -u USER -l
MISSING-CMD docker | docker compose logs -f SERVICE | Follow one compose service's logs | docker has 10 rows while htop has 30; also: docker compose down, docker rm -f CONTAINER, docker stats --no-stream, docker inspect CONTAINER
MISSING-TOOL lsblk | new disks, mounts and fstab; "list disks" finds only a df pipe | lsblk -f ; sudo mount /dev/DEVICE /mnt ; findmnt
MISSING-TOOL dig | "dns lookup" finds nothing | dig +short HOST ; dig @1.1.1.1 HOST ; resolvectl status
MISSING-TOOL netplan | it is Ubuntu's network config tool, not ifconfig | sudo netplan try ; sudo netplan apply ; sudo netplan get
MISSING-TOOL usermod | adding users and sudo rights; "add user to group" finds nothing | sudo adduser USER ; sudo usermod -aG GROUP USER ; id USER
MISSING-TOOL openssl | checking a certificate's expiry is a weekly task | openssl s_client -connect HOST:443 -servername HOST </dev/null | openssl x509 -noout -dates ; openssl x509 -in FILE -noout -text ; openssl rand -hex 32
MISSING-CMD git | git rebase -i HEAD~3 | Squash or reword the last 3 commits | also missing: git merge BRANCH, git remote -v, git tag
MISSING-TOOL uptime | "reboot" and "who is logged in" find nothing | uptime ; last reboot ; who
MISSING-TOOL unzip | "zip" finds nothing; tar is covered but zip is not | unzip FILE.zip -d DIR ; unzip -l FILE.zip ; zip -r ARCHIVE.zip DIR
MISSING-TOOL timedatectl | timezone and NTP on new servers | timedatectl ; sudo timedatectl set-timezone Europe/Berlin ; hostnamectl set-hostname NAME
MISSING-TOOL dmesg | OOM kills and disk errors; "out of memory" finds nothing | sudo dmesg -T | tail ; sudo dmesg -T | grep -i oom ; sudo dmesg -w
MISSING-TOOL watch | rerun a check until it changes | watch -n 2 'COMMAND' ; watch -d df -h ; watch -n1 'ss -s'
MISSING-CMD systemctl | sudo systemctl edit SERVICE | Override a unit safely (drop-in) | also missing: systemctl cat SERVICE, systemctl list-timers, systemctl is-enabled SERVICE
WRONG data/commands.tsv:136 | `ps aux | grep -i NAME | grep -v grep` is the anti-pattern pgrep replaces (line 97 already does it) | cut it, or use pgrep -af 'NAME'
WRONG data/commands.tsv:161 | `apt list --installed | grep` prints "WARNING: apt does not have a stable CLI interface" and is slow | dpkg -l | grep KEYWORD, or dpkg -s PACKAGE
WRONG data/commands.tsv:203 | `ufw default deny outgoing` has no warning, yet it breaks DNS, apt and NTP at once | description: "Block all outgoing traffic by default (allow 53, 80, 443, 123 first!)"
WRONG data/commands.tsv:385 | `du -sh *` skips dotfiles and dot-directories, often the actual culprit (.cache, .local) | du -sh -- * .[!.]* | sort -rh, or add "(skips hidden files)"
WRONG data/commands.tsv:29 | two "count lines" rows (29 grep -c '', 42 awk END) and neither is wc -l | replace with wc -l FILE, or cut both
WRONG data/commands.tsv:218 | IP/24 hardcodes the prefix; users with /16 or /32 will copy it as is (also lines 219, 229, 230) | IP/PREFIX and NETWORK/PREFIX
WRONG data/commands.tsv:243 | ifconfig is not installed on Ubuntu (net-tools); /sbin/ifconfig in 243-246 but plain ifconfig in 247-252 | drop the tool for netplan, or use plain ifconfig and note "sudo apt install net-tools"
WRONG data/commands.tsv:252 | changing the MAC fails while the interface is up | description: "Change the MAC address (bring IFACE down first)"
WRONG data/commands.tsv:90 | padding: duplicates 76 (-C); also 91 dups 78+67, 84 dups 74+67, 77 dups 68, 89/92/93 (-p $$, --help, --version) teach nothing | cut them and spend the rows on kill/tail/chown
WRONG data/commands.tsv:279 | iperf3 padding: -4/-6 (279-280), -f M (284), -Z (291), -B IP (290) are used yearly, if ever | cut them; a 30-row quota for iperf3 and htop is the wrong priority (CLAUDE.md rule)
WRONG data/commands.tsv:366 | correct, but curl 7.82+ (Ubuntu 24.04 ships 8.5) has a shorter form | curl --json '{"KEY": "VALUE"}' URL
WRONG selftest.sh:47 | --host probes `curl --help` and `ps --help`, which list only a few options, so 8 curl and 30 ps rows are SKIP on stock (minimized) Ubuntu 24.04: 56 of 410 unjudged | probe `curl --help all` and `ps --help all`; for git, `git help SUB` needs man, so say "run unminimize"
WRONG selftest.sh:43 | MISSING ping/ssh/ifconfig does not tell me what to install | name the package: iputils-ping, openssh-client, net-tools
UNTESTED Ctrl+R UI, Enter/placeholder prompts, Ctrl+S/Ctrl+D/Ctrl+O | no Docker daemon in this environment; search judged by simulating rank() in src/main.rs on data/commands.tsv
UNTESTED bash selftest.sh ubuntu:24.04 (container run) | no Docker daemon; only `bash selftest.sh --host` ran: OK 324 FAIL 0 SKIP 56 MISSING 30
