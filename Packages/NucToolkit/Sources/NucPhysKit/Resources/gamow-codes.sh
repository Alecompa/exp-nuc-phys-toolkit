#!/bin/zsh
# Connects TALYS to Gamow on a Mac, and installs TALYS first if you ask for it.
#
#   zsh gamow-codes.sh connect [TALYS folder]   use a TALYS that is already installed
#   zsh gamow-codes.sh install [new folder]     download and compile TALYS, then connect it (default ~/talys)
#   zsh gamow-codes.sh remove                   disconnect (TALYS itself is not touched)
#
# Gamow runs in Apple's sandbox and cannot start other programs, except scripts that you place yourself in its
# Application Scripts folder. This script writes one such file, gamow-talys.sh, which runs TALYS in a temporary
# folder and returns one table. Nothing is installed with administrator rights.
set -euo pipefail

BUNDLE=${GAMOW_BUNDLE:-com.acompagnucci.gamow.mac}
SCRIPTS="$HOME/Library/Application Scripts/$BUNDLE"
HELPER="$SCRIPTS/gamow-talys.sh"

fail() { print -u2 "gamow-codes: $1"; exit 1; }

check() {  # a folder is a usable TALYS if it has the program and its data
  [[ -x "$1/bin/talys" ]] || fail "$1/bin/talys not found. Give the TALYS folder, or use: install"
  [[ -f "$1/structure/abundance/H.abun" ]] || fail "$1/structure is missing or incomplete"
}

find_talys() {
  local exe d
  for d in "${TALYS_DIR:-}" "$HOME/talys"; do
    [[ -n "$d" && -x "$d/bin/talys" ]] && { print -r -- "$d"; return; }
  done
  exe=$(command -v talys) || fail "TALYS not found. Give its folder: connect /path/to/talys"
  print -r -- "${exe:A:h:h}"
}

connect() {
  local dir=${1:-$(find_talys)}
  dir=${dir:A}
  check "$dir"
  mkdir -p "$SCRIPTS"
  {
    print -r -- '#!/bin/zsh'
    print -r -- '# Written by gamow-codes.sh. Reads a TALYS input file from standard input, prints the table named in $1.'
    print -r -- "export TALYS_DIR=${(qq)dir}"
    cat <<'HELPER_END'
set -uo pipefail
[[ "${1:-}" =~ '^rp[0-9]{6}\.tot$' ]] || { print -u2 "unexpected table name"; exit 64; }
work=$(mktemp -d "${TMPDIR:-/tmp}/gamow-talys.XXXXXX") || exit 73
trap 'rm -rf "$work"' EXIT
cd "$work" || exit 73
cat > talys.inp
# TALYS is stopped after 15 minutes.
/usr/bin/perl -e 'alarm 900; exec @ARGV or exit 127' "$TALYS_DIR/bin/talys" < talys.inp > talys.out 2> talys.err
code=$?
if ! grep -q 'successful calculation' talys.out; then
  print -u2 "TALYS stopped (code $code)."
  tail -n 8 talys.out talys.err >&2
  exit 70
fi
# A closed channel has no table: that is a result, not a failure.
[[ -f "$1" ]] && cat "$1"
exit 0
HELPER_END
  } > "$HELPER"
  chmod 700 "$HELPER"
  print "Testing: p + 27Al at 1 MeV…"
  local table
  table=$(printf 'projectile p\nelement al\nmass 27\nenergy 1.0 2.0 0.5\n' | "$HELPER" rp014028.tot) && [[ "$table" == *TALYS* ]] \
    || fail "the test calculation failed; run $dir/bin/talys by hand to see why"
  print "Connected: $dir\nIn Gamow, open TALYS and press Run."
}

install_talys() {
  local dir=${1:-$HOME/talys}
  [[ -e "$dir" ]] && fail "$dir already exists. Use: connect $dir"
  command -v git > /dev/null || fail "git is missing. Install Apple's tools with: xcode-select --install"
  command -v gfortran > /dev/null || fail "gfortran is missing. Install it, for instance with Homebrew: brew install gcc"
  local free=$(df -g "${dir:h}" | awk 'NR==2 {print $4}')
  (( free >= 15 )) || fail "TALYS needs about 11 GB (15 GB while installing); ${dir:h} has $free GB free"
  print "Downloading TALYS (about 11 GB on disk) to $dir…"
  git clone --depth 1 https://github.com/arjankoning1/talys.git "$dir"
  "$dir/install_talys.bash" FC=gfortran
  connect "$dir"
}

case "${1:-}" in
  connect) connect "${2:-}" ;;
  install) install_talys "${2:-}" ;;
  remove) [[ -f "$HELPER" ]] && rm "$HELPER"; print "Disconnected." ;;
  *) sed -n '2,11p' "$0"; exit 64 ;;
esac
