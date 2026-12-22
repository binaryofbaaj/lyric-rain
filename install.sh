#!/bin/sh
# lyric-rain installer. Usage:
#   curl -fsSL https://raw.githubusercontent.com/binaryofbaaj/lyric-rain/main/install.sh | sh
# Options (environment): PREFIX=~/.local (install location), LYRIC_RAIN_FROM_SOURCE=1 (build instead of download).
set -eu

REPO="${LYRIC_RAIN_REPO:-binaryofbaaj/lyric-rain}"
PREFIX="${PREFIX:-$HOME/.local}"

say() { printf '\033[38;5;218mlyric-rain\033[0m %s\n' "$1"; }
fail() { printf '\033[1;31mlyric-rain\033[0m %s\n' "$1" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || fail "This installer is for macOS. On Windows, see install.ps1 in the README."
major=$(sw_vers -productVersion | cut -d. -f1)
[ "$major" -ge 13 ] || fail "lyric-rain needs macOS 13 Ventura or later (this Mac runs $(sw_vers -productVersion))."

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

if [ "${LYRIC_RAIN_FROM_SOURCE:-0}" != "1" ] &&
   curl -fsSL "https://github.com/$REPO/releases/latest/download/lyric-rain-macos.tar.gz" -o "$tmp/lyric-rain.tar.gz" 2>/dev/null; then
    tar -xzf "$tmp/lyric-rain.tar.gz" -C "$tmp"
    say "Downloaded the latest release."
else
    if ! xcrun --find swiftc >/dev/null 2>&1; then
        xcode-select --install 2>/dev/null || true
        fail "Building needs Apple's Command Line Tools. Finish their install, then run this again."
    fi
    say "Building from source..."
    curl -fsSL "https://github.com/$REPO/archive/refs/heads/main.tar.gz" | tar -xz -C "$tmp"
    src=$(find "$tmp" -maxdepth 1 -type d -name 'lyric-rain*' | head -n 1)
    (cd "$src" && make -s .build/lyric-rain) || fail "Build failed."
    mkdir -p "$tmp/lyric-rain/bin" && cp "$src/.build/lyric-rain" "$tmp/lyric-rain/bin/"
fi

[ -x "$tmp/lyric-rain/bin/lyric-rain" ] || fail "The download didn't contain lyric-rain."
mkdir -p "$PREFIX/bin"
cp "$tmp/lyric-rain/bin/lyric-rain" "$PREFIX/bin/lyric-rain"
xattr -d com.apple.quarantine "$PREFIX/bin/lyric-rain" 2>/dev/null || true
"$PREFIX/bin/lyric-rain" --help >/dev/null || fail "Installed, but lyric-rain didn't start. Try LYRIC_RAIN_FROM_SOURCE=1."

case ":$PATH:" in
    *":$PREFIX/bin:"*) ;;
    *)
        rc="$HOME/.zshrc"
        [ "${SHELL##*/}" = "bash" ] && rc="$HOME/.bash_profile"
        line="export PATH=\"$PREFIX/bin:\$PATH\""
        if ! grep -qsF "$line" "$rc"; then
            printf '\n# Added by the lyric-rain installer\n%s\n' "$line" >> "$rc"
            say "Added $PREFIX/bin to your PATH in $rc. Open a new terminal tab to use it."
        fi
        ;;
esac

say "Installed. Run:  lyric-rain"
say "Play something in Spotify or Apple Music, or try:  lyric-rain --demo"
say "Uninstall:  rm \"$PREFIX/bin/lyric-rain\" && rm -rf ~/Library/Caches/lyric-rain"
