# Runs README's "Build on Ubuntu" block, as written, in a clean Ubuntu as a user with sudo. Run on Linux: bash tests/native.sh
set -eu
sed -n '/^```bash ubuntu$/,/^```$/{//!p}' README.md > /tmp/steps.sh
[ -s /tmp/steps.sh ] || { echo '::error::README.md has no `bash ubuntu` block'; exit 1; }
docker run --rm -i -v "$PWD:/src:ro" -v /tmp/steps.sh:/steps.sh:ro ubuntu:24.04 bash -ex <<'EOF'
apt-get update -q && apt-get install -qy sudo > /dev/null
useradd -m u && echo 'u ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/u
cp -r /src /home/u/bashpedia && chown -R u: /home/u/bashpedia
sudo -u u -H bash -exc 'cd ~/bashpedia && bash -ex /steps.sh'
sudo -u u -H bash -exc '. ~/.cargo/env; cd ~/bashpedia
  rustup toolchain install 1.88 --profile minimal && cargo +1.88 build --locked # the oldest Rust we claim
  ~/.local/lib/bashpedia/bashpedia --export < /dev/null
  [ "$(grep -c bashpedia.bash ~/.bashrc)" = 1 ]'
echo 'ALL OK: native'
EOF
