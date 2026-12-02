#!/usr/bin/env bash
# Tests macOS Homebrew activation and automatic installation helpers in
# install.sh without touching the real system or network.
set -euo pipefail

ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)
T=$(cd "$(mktemp -d)" && pwd -P)
trap 'rm -rf "$T"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

eval "$(sed -n '/^say()/p' "$ROOT/install.sh")"
eval "$(sed -n '/^die()/p' "$ROOT/install.sh")"
eval "$(sed -n '/^have()/p' "$ROOT/install.sh")"
eval "$(sed -n '/^activate_brew_from()/,/^}/p' "$ROOT/install.sh")"
eval "$(sed -n '/^activate_brew()/,/^}/p' "$ROOT/install.sh")"
eval "$(sed -n '/^install_homebrew()/,/^}/p' "$ROOT/install.sh")"

# --- 1. activate_brew_from finds an off-PATH brew and forces bash shellenv ---
brew_root="$T/opt/homebrew"
mkdir -p "$brew_root/bin" "$T/empty-path"
cat > "$brew_root/bin/brew" <<EOF
#!/usr/bin/env sh
if [ "\$1" = shellenv ]; then
  case "\${SHELL:-}" in
    *zsh*) printf 'fpath[1,0]="%s/share/zsh/site-functions";\n' "$brew_root" ;;
    *) printf 'export HOMEBREW_PREFIX="%s"; export PATH="%s/bin:\$PATH";\n' "$brew_root" "$brew_root" ;;
  esac
  exit 0
fi
exit 0
EOF
chmod +x "$brew_root/bin/brew"

saved_path=$PATH
saved_shell=${SHELL:-}
SHELL=/bin/zsh
export SHELL
PATH="/usr/bin:/bin"
export PATH

if activate_brew_from "$T/missing/brew"; then
  fail "activate_brew_from succeeded when no brew candidate existed"
fi
activate_brew_from "$T/missing/brew" "$brew_root/bin/brew" \
  || fail "activate_brew_from did not activate an off-PATH brew"
[ "${HOMEBREW_PREFIX:-}" = "$brew_root" ] \
  || fail "HOMEBREW_PREFIX was not exported by shellenv"
[ "$(command -v brew)" = "$brew_root/bin/brew" ] \
  || fail "brew was not added to PATH"

# --- 2. install_homebrew downloads, executes, cleans up, and activates brew --
mkdir -p "$T/stub-bin" "$T/tmp"
cat > "$T/stub-bin/curl" <<'CURL'
#!/usr/bin/env sh
out=
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) out=$2; shift 2 ;;
    *) shift ;;
  esac
done
[ -n "$out" ] || exit 2
cat > "$out" <<'INST'
#!/usr/bin/env bash
set -euo pipefail
echo "stub homebrew installer ran"
if [ "${STUB_BREW_FAIL:-0}" = 1 ]; then
  exit 1
fi
printf '#!/usr/bin/env sh\nexit 0\n' > "$STUB_BREW_DEST/brew"
chmod +x "$STUB_BREW_DEST/brew"
INST
CURL
chmod +x "$T/stub-bin/curl"

# Success path: stub installer places brew on PATH and temp file is removed.
export TMPDIR="$T/tmp"
export STUB_BREW_DEST="$T/stub-bin"
export STUB_BREW_FAIL=0
PATH="$T/stub-bin:/usr/bin:/bin"
export PATH
out=$(install_homebrew </dev/null 2>&1) || fail "install_homebrew failed: $out"
printf '%s\n' "$out" | grep -Fq "stub homebrew installer ran" \
  || fail "Homebrew installer output did not stream"
[ -x "$T/stub-bin/brew" ] || fail "stub brew was not installed"
if ls "$T/tmp"/homebrew-install.* >/dev/null 2>&1; then
  fail "install_homebrew left a temp file behind after success"
fi

# Failure path: non-zero installer exit dies cleanly and removes temp file.
rm -f "$T/stub-bin/brew"
export STUB_BREW_FAIL=1
rc=0
out=$( (install_homebrew </dev/null) 2>&1 ) || rc=$?
[ "$rc" -ne 0 ] || fail "install_homebrew succeeded when installer exited 1"
printf '%s\n' "$out" | grep -Fq "Homebrew installation did not complete" \
  || fail "missing failure guidance: $out"
if ls "$T/tmp"/homebrew-install.* >/dev/null 2>&1; then
  fail "install_homebrew left a temp file behind after failure"
fi

PATH=$saved_path
export PATH
if [ -n "$saved_shell" ]; then
  SHELL=$saved_shell
  export SHELL
fi

echo "install.sh Homebrew activation and auto-install helpers behave cleanly"
