#!/bin/sh
# Installs Amber's command on macOS or Linux from a signed release (specs/self-serve.md, "Step 1: signed releases").
# This file is published in the public repository summationai/amber-install, and the install line takes it from
# there at one pinned commit. It trusts one key, pinned below, and never a key or a file from the site.
#
# Before it changes anything on the machine, it checks the OS and CPU, the way to ~/.amber and an existing door file.
# It reads releases/latest.json from the release bucket and checks its signature and its expiry by this machine's
# clock. It reads the release's manifest, checks that its SHA-256 is the one latest.json names, and checks its
# signature. It refuses a release older than the one installed here, by the sequence in the signed latest.json, which
# grows only when the release moves to a later commit of main. Then it downloads the bundle for this machine
# from the bucket and checks its SHA-256 against the manifest. Only then does it install.
#
# It unpacks the bundle into $HOME/.amber/client, puts the Rust command at $HOME/.amber/bin/amber-cli, and links
# amber into $HOME/.local/bin. It keeps the release key in $HOME/.amber/release-key, so that amber checks each update
# against the same key. It writes $HOME/.amber/door, mode 600, with the door's address and its pin, and never a key.
# At its end it asks for the invite code on the terminal, through `amber login --invite`, which makes the key.
set -eu
umask 022

# Filled when the installer is published. While any is still a placeholder, the installer changes nothing.
RELEASES_URL='https://releases.ac0.app'
RELEASE_KEY='ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGd7tkE6sNL/YmRxaWt8ftZRiv5gsI6O1DQs1Y8EHzn3'
DOOR_URL='@DOOR_URL@'
DOOR_NAME='@DOOR_NAME@'
DOOR_PIN='@DOOR_PIN@'

say() { echo "amber: $*" >&2; }
stop() { say "$*"; exit 1; }

case "$RELEASES_URL$RELEASE_KEY$DOOR_URL$DOOR_NAME" in
  *@*) stop "this installer is not published yet. Nothing was changed." ;;
esac
case "$DOOR_PIN" in @*) stop "this installer is not published yet. Nothing was changed." ;; esac

os_raw=$(uname -s)
if [ "$os_raw" = Darwin ]; then
  os=darwin
  if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || true)" = 1 ]; then arch=arm64
  elif [ "$(uname -m)" = x86_64 ]; then arch=x86_64
  else stop "this Mac's CPU is $(uname -m), and Amber is built for arm64 and x86_64 only. Nothing was changed."
  fi
  uid_of() { stat -f %u "$1"; }
  mode_of() { stat -f %Lp "$1"; }
elif [ "$os_raw" = Linux ]; then
  os=linux
  case "$(uname -m)" in
    x86_64|amd64) arch=x86_64 ;;
    aarch64|arm64) arch=arm64 ;;
    *) stop "this Linux host's CPU is $(uname -m), and Amber is built for x86_64 and arm64 only. Nothing was changed." ;;
  esac
  uid_of() { stat -c %u "$1"; }
  mode_of() { stat -c %a "$1"; }
else
  stop "Amber's installer is for macOS and Linux only (got $os_raw). Nothing was changed."
fi

if command -v sha256sum >/dev/null 2>&1; then
  sha256_of() { sha256sum "$1" | cut -d' ' -f1; }
elif command -v shasum >/dev/null 2>&1; then
  sha256_of() { shasum -a 256 "$1" | cut -d' ' -f1; }
else
  stop "neither sha256sum nor shasum is installed. Nothing was changed."
fi
command -v curl >/dev/null 2>&1 || stop "curl is not installed. Install curl, then run this installer again. Nothing was changed."

tmp=$(mktemp -d)
new=""
trap 'rm -rf "$tmp"; if [ -n "$new" ]; then rm -rf "$new"; fi' EXIT
trap 'exit 1' HUP INT TERM

# ssh-keygen checks the signatures. `-Y verify` needs OpenSSH 8.1 or later. A signature made once for this check, by a
# key used for nothing else, proves that this machine's ssh-keygen can check one.
need_openssh="ssh-keygen from OpenSSH 8.1 or later is needed to check Amber's signature. On Linux it comes with the package openssh-client (for example: sudo apt-get install openssh-client). Nothing was changed."
command -v ssh-keygen >/dev/null 2>&1 || stop "$need_openssh"
printf 'amber-selftest namespaces="amber-selftest" ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHpDu1zEPnrXdqZKANDLnAnnf1Isc5F5I3kJisltBELD\n' > "$tmp/selftest-signers"
cat > "$tmp/selftest.sig" <<'SIG'
-----BEGIN SSH SIGNATURE-----
U1NIU0lHAAAAAQAAADMAAAALc3NoLWVkMjU1MTkAAAAgekO7XMQ+etd2pkoA0MucCed/Ui
xzkXkjeQmKyW0EQsMAAAAOYW1iZXItc2VsZnRlc3QAAAAAAAAABnNoYTUxMgAAAFMAAAAL
c3NoLWVkMjU1MTkAAABA/C3HQvsNywLMhDQRraef6HzA6OdeRcbmPuh+QND6W4X1gsdzxQ
w8cgtaTdJReaeLg+TTTDSJ54f7LlieA8DLDg==
-----END SSH SIGNATURE-----
SIG
printf 'amber-release ssh-keygen self-test\n' | ssh-keygen -Y verify -f "$tmp/selftest-signers" -I amber-selftest \
  -n amber-selftest -s "$tmp/selftest.sig" >/dev/null 2>&1 || stop "$need_openssh"

printf 'amber-release namespaces="amber-release" %s\n' "$RELEASE_KEY" > "$tmp/allowed_signers"
signed() { ssh-keygen -Y verify -f "$tmp/allowed_signers" -I amber-release -n amber-release -s "$1.sig" < "$1" >/dev/null 2>&1; }
get() { curl -fsSL --proto '=https,file' "$RELEASES_URL/$1" -o "$tmp/$2" || stop "the download of $1 failed. Nothing was changed."; }

case "$HOME" in /*) ;; *) stop "HOME must be a full path. Nothing was changed." ;; esac

home="$HOME/.amber"
bin="$home/bin"
door="$home/door"
cli="$bin/amber-cli"

me=$(id -u)
at="$HOME"
while :; do
  if [ -L "$at" ] || [ ! -d "$at" ]; then stop "$at is a link or not a directory, and each directory on the way to $home must be a plain one. Nothing was changed."; fi
  owner=$(uid_of "$at")
  mode=$(mode_of "$at")
  if [ "$owner" != "$me" ] && [ "$owner" != 0 ]; then stop "$at belongs to another user, and each directory on the way to $home must be yours or root's. Nothing was changed."; fi
  if [ $((0$mode & 022)) -ne 0 ]; then stop "other users can change $at (mode $mode), and only you or root may change the way to $home. Nothing was changed."; fi
  [ "$at" = / ] && break
  at=$(dirname "$at")
done
for at in "$home" "$bin"; do
  if [ -e "$at" ] || [ -L "$at" ]; then
    if [ -L "$at" ] || [ ! -d "$at" ] || [ ! -O "$at" ]; then stop "$at must be a directory of yours, and not a link. Nothing was changed."; fi
    mode=$(mode_of "$at")
    if [ $((0$mode & 022)) -ne 0 ]; then stop "other users can change $at (mode $mode). Run chmod go-w $at, then run this installer again. Nothing was changed."; fi
  fi
done

keep=0
if [ -e "$door" ] || [ -L "$door" ]; then
  if [ -L "$door" ] || [ ! -f "$door" ] || [ ! -r "$door" ]; then stop "$door is there, and it is not a plain file this installer can read. Nothing was changed."; fi
  had_url=$(sed -n 's/^[[:space:]]*AMBER_URL=[[:space:]]*//p' "$door" | sed 's/[[:space:]]*$//' | grep . | tail -n 1 || true)
  had_pin=$(sed -n 's/^[[:space:]]*AMBER_PIN=[[:space:]]*//p' "$door" | sed 's/[[:space:]]*$//' | grep . | tail -n 1 || true)
  if [ "$had_url" != "$DOOR_URL" ] || [ "$had_pin" != "$DOOR_PIN" ]; then
    say "this machine's door file, $door, names another door or another pin than this installer:"
    say "  the file:      ${had_url:-no door}, pin ${had_pin:-none}"
    say "  the installer: $DOOR_URL, pin ${DOOR_PIN:-none}"
    stop "Nothing was changed. Ask rc which is right, over another channel such as a call. Do not edit or remove the door file unless rc gives you a new pin that way."
  fi
  keep=1
fi

# The latest release: signed, not expired, and naming its manifest by SHA-256.
get releases/latest.json latest.json
get releases/latest.json.sig latest.json.sig
signed "$tmp/latest.json" || stop "releases/latest.json does not carry Amber's signature. Nothing was changed."
field() { sed -n "s/^  \"$1\": $2,\{0,1\}\$/\\1/p" "$3"; }
release=$(field release '"\(r-[0-9]\{8\}-[0-9a-f]\{7\}\)"' "$tmp/latest.json")
manifest_sha=$(field manifest_sha256 '"\([0-9a-f]\{64\}\)"' "$tmp/latest.json")
sequence=$(field sequence '\([0-9]\{1,12\}\)' "$tmp/latest.json")
expires=$(field expires_unix '\([0-9]\{1,12\}\)' "$tmp/latest.json")
[ -n "$release" ] && [ -n "$manifest_sha" ] && [ -n "$sequence" ] && [ -n "$expires" ] || stop "releases/latest.json is not in the form this installer reads. Nothing was changed."
now=$(date +%s)
[ "$now" -lt "$expires" ] || stop "releases/latest.json expired, by this machine's clock. Check the clock, or try again later. Nothing was changed."

get "releases/$release/manifest.json" manifest.json
get "releases/$release/manifest.json.sig" manifest.json.sig
[ "$(sha256_of "$tmp/manifest.json")" = "$manifest_sha" ] || stop "the manifest of $release is not the one releases/latest.json names. Nothing was changed."
signed "$tmp/manifest.json" || stop "the manifest of $release does not carry Amber's signature. Nothing was changed."
[ "$(field name '"\(r-[0-9]\{8\}-[0-9a-f]\{7\}\)"' "$tmp/manifest.json")" = "$release" ] || stop "the manifest of $release names another release. Nothing was changed."

# Never an older release than the one installed here, by the signed sequence, which an older build cannot raise.
if [ -f "$home/release" ]; then
  had_sequence=$(sed -n 's/^sequence=\([0-9]\{1,12\}\)$/\1/p' "$home/release")
  had_release=$(sed -n 's/^release=\(r-[0-9]\{8\}-[0-9a-f]\{7\}\)$/\1/p' "$home/release")
  if [ -n "$had_sequence" ]; then
    if [ "$sequence" -lt "$had_sequence" ]; then
      stop "$release is older than $had_release, which is installed here. Nothing was changed."
    fi
    if [ "$sequence" = "$had_sequence" ] && [ "$release" != "$had_release" ]; then
      stop "$release has the same sequence as $had_release, which is installed here. Nothing was changed."
    fi
  fi
fi

file="amber-$os-$arch.tar.gz"
want=$(sed -n "s/^    {\"path\": \"amber-$os-$arch\\.tar\\.gz\", \"size\": [0-9]\\{1,12\\}, \"sha256\": \"\\([0-9a-f]\\{64\\}\\)\"},\\{0,1\\}\$/\\1/p" "$tmp/manifest.json")
[ -n "$want" ] || stop "the manifest of $release holds no $file. Nothing was changed."
get "releases/$release/$file" "$file"
[ "$(sha256_of "$tmp/$file")" = "$want" ] || stop "the download of $file did not match the manifest's SHA-256. Nothing was changed."

if [ ! -d "$home" ]; then mkdir -m 700 "$home"; fi
if [ ! -d "$bin" ]; then mkdir -m 700 "$bin"; fi
new="$home/client.new.$$"
rm -rf "$new"
mkdir "$new"
tar -xzf "$tmp/$file" -C "$new" || stop "the download could not be unpacked. An earlier install is as it was."
for part in spike/v01/amber spike/term/attach.py bin/amber-cli MANIFEST; do
  [ -f "$new/$part" ] || stop "the download holds no $part. An earlier install is as it was."
done
version=$("$new/spike/v01/amber" version 2>/dev/null) || stop "the amber program would not run. Install Python 3, then run this installer again. An earlier install is as it was."
cli_version=$("$new/bin/amber-cli" --human version 2>/dev/null) || stop "amber-cli would not run on this machine. An earlier install is as it was."
cli_version=${cli_version#amber }

mv -f "$new/bin/amber-cli" "$cli.new.$$"
chmod 755 "$cli.new.$$"
mv -f "$cli.new.$$" "$cli"
rmdir "$new/bin" 2>/dev/null || true
old="$home/client.old.$$"
if [ -e "$home/client" ] || [ -L "$home/client" ]; then mv "$home/client" "$old"; fi
mv "$new" "$home/client"
new=""
if [ -e "$old/.state" ] || [ -L "$old/.state" ]; then mv "$old/.state" "$home/client/.state"; fi
rm -rf "$old"
mkdir -p "$HOME/.local/bin"
rm -f "$HOME/.local/bin/amber"
ln -s "$home/client/spike/v01/amber" "$HOME/.local/bin/amber"

cp "$tmp/allowed_signers" "$home/release-key.new.$$"
chmod 600 "$home/release-key.new.$$"
mv -f "$home/release-key.new.$$" "$home/release-key"
printf 'release=%s\nsequence=%s\n' "$release" "$sequence" > "$home/release.new.$$"
mv -f "$home/release.new.$$" "$home/release"

if [ "$keep" = 0 ]; then
  (umask 077 && set -C && printf 'AMBER_URL=%s\nAMBER_PIN=%s\nAMBER_CLI=%s\n' "$DOOR_URL" "$DOOR_PIN" "$cli" > "$door") || stop "$door could not be written. Run this installer again."
  chmod 600 "$door"
fi

echo "Installed $version ($release), with amber-cli $cli_version."
case ":$PATH:" in *":$HOME/.local/bin:"*) ;; *) echo "Add amber to your PATH: export PATH=\"\$HOME/.local/bin:\$PATH\"" ;; esac
if [ "$keep" = 1 ]; then echo "This machine's door file is as it was."; fi
echo "Amber's server: $DOOR_NAME"
echo
if [ -e "$home/key" ] || [ -L "$home/key" ]; then
  echo "This machine has a key already. Check it with: amber login --check"
elif (: </dev/tty) 2>/dev/null; then
  echo "Paste the invite code you were sent, and press Enter."
  if "$HOME/.local/bin/amber" login --invite </dev/tty; then
    echo
    echo "You are in. Run amber claude in a project folder."
  else
    echo
    echo "Sign-in did not finish. Run amber login --invite and paste your invite code again."
  fi
else
  echo "Next: run amber login --invite and paste the invite code you were sent."
fi
