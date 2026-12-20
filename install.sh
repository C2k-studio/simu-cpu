#!/bin/sh
# install.sh -- download simucli from the releases of github.com/C2k-studio/simu-cpu, check its SHA-256 and put it in a folder.
#   curl -fsSL https://raw.githubusercontent.com/C2k-studio/simu-cpu/main/install.sh | sh
# Options (after `sh -s --`): --dir FOLDER (default: $PREFIX/bin on Termux and cmf, else ~/.local/bin), --version X.Y.Z (default: the latest)
# SIMU86_BASE=URL downloads from another place (a mirror, or file:///folder).
set -eu
REPO="C2k-studio/simu-cpu"
DIR=""
VERSION=""
while [ $# -gt 0 ]; do
    case "$1" in
        --dir) [ $# -ge 2 ] || { echo "install: --dir needs a folder"; exit 1; }; DIR="$2"; shift 2 ;;
        --version) [ $# -ge 2 ] || { echo "install: --version needs a number"; exit 1; }; VERSION="$2"; shift 2 ;;
        -h|--help) sed -n '2,5p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "install: unknown option '$1' (try --help)"; exit 1 ;;
    esac
done
# cmf: the folder of the commands belongs to the system there (a plain cp or mv into it asks for root): ex is the one that writes in it
if [ -n "${CMF:-}" ] && [ -z "$DIR" ] && command -v ex >/dev/null 2>&1; then
    echo "install: this is cmf: ex installs simucli ( ex install simucli )"
    [ -z "$VERSION" ] || echo "install: ex takes the newest version (--version is ignored here)"
    exec ex install -y simucli
fi
# the file of the release for this machine: simucli (ARM64, as always) or simucli-linux-x86_64 (Linux x86-64, also in WSL)
case "$(uname -s)-$(uname -m)" in
    Linux-aarch64|Linux-arm64) ASSET="simucli" ;;
    Linux-x86_64|Linux-amd64) ASSET="simucli-linux-x86_64" ;;
    Linux-armv7l|Linux-armv8l|Linux-armv7*) ASSET="simucli-linux-arm32" ;;
    MINGW*|MSYS*|CYGWIN*|Windows*) echo "install: on Windows download simucli-windows-x86_64.exe from https://github.com/C2k-studio/simu-cpu/releases (and check it against SHA256SUMS)"; exit 1 ;;
    *) echo "install: simucli runs on Linux ARM64, ARM32 and x86-64 (this machine is $(uname -s) $(uname -m)); build it from the source (README)"; exit 1 ;;
esac
fetch() {   # fetch URL FILE
    case "$1" in file://*) cp "${1#file://}" "$2"; return ;; esac
    if command -v curl >/dev/null 2>&1; then curl -fsSL -o "$2" "$1"
    elif command -v wget >/dev/null 2>&1; then wget -q -O "$2" "$1"
    elif command -v jurl >/dev/null 2>&1; then jurl -fsSL -o "$2" "$1"
    else echo "install: curl, wget or jurl is needed"; exit 1; fi
}
if [ -n "${SIMU86_BASE:-}" ]; then BASE="$SIMU86_BASE"
elif [ -n "$VERSION" ]; then BASE="https://github.com/$REPO/releases/download/v$VERSION"
else BASE="https://github.com/$REPO/releases/latest/download"; fi
if [ -z "$DIR" ]; then if [ -n "${PREFIX:-}" ]; then DIR="$PREFIX/bin"; else DIR="$HOME/.local/bin"; fi; fi
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
echo "downloading from $BASE ..."
fetch "$BASE/SHA256SUMS" "$TMP/SHA256SUMS"
fetch "$BASE/$ASSET" "$TMP/simucli"
WANT="$(grep " $ASSET\$" "$TMP/SHA256SUMS" | cut -d' ' -f1)"
HAVE="$(sha256sum "$TMP/simucli" | cut -d' ' -f1)"
[ -n "$WANT" ] && [ "$WANT" = "$HAVE" ] || { echo "install: the checksum of simucli does not match, nothing installed"; exit 1; }
mkdir -p "$DIR"
cp "$TMP/simucli" "$DIR/.simucli.new"
chmod +x "$DIR/.simucli.new"
mv -f "$DIR/.simucli.new" "$DIR/simucli"
ln -sf simucli "$DIR/simu86"            # the old name stays for a few releases (it prints one line that the name changed)
echo "installed: $DIR/simucli  ($("$DIR/simucli" version))"
case ":$PATH:" in *":$DIR:"*) ;; *) echo "add the folder to your PATH:  export PATH=\"$DIR:\$PATH\"" ;; esac
