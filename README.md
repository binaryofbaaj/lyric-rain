# lyric-rain

**The song you're playing, its lyrics falling like rain.**

lyric-rain follows whatever is playing in Spotify or Apple Music and finds its time-synced lyrics. As each line is sung, its letters fall through a curtain of katakana rain and land in place. When the next line comes, the old one crumbles and drifts down into a glowing pool at the bottom of the screen, which slowly fades.

![a line landing while the last one falls away](docs/preview.png)

![the sakura, ink, tide and matrix themes](docs/themes.png)

## Install

**macOS 13 or later**, Apple Silicon or Intel, in Terminal:

```sh
curl -fsSL https://raw.githubusercontent.com/binaryofbaaj/lyric-rain/main/install.sh | sh
```

Then play a song and run:

```sh
lyric-rain
```

The first time, macOS asks whether your terminal may control Spotify or Music. Allow it; that's how lyric-rain reads the song name and position. You can change this later in **System Settings → Privacy & Security → Automation**.

**Windows 10 or 11**, in PowerShell or Windows Terminal:

```powershell
irm https://raw.githubusercontent.com/binaryofbaaj/lyric-rain/main/install.ps1 | iex
```

On Windows it follows whatever is in the volume flyout's media controls: Spotify, the Media Player app, a browser tab, and so on.

**From source:** `git clone https://github.com/binaryofbaaj/lyric-rain && cd lyric-rain && make install` (on Windows, with [Swift](https://www.swift.org/install/windows/) installed: `.\build.ps1`)

**Uninstall:** `rm ~/.local/bin/lyric-rain && rm -rf ~/Library/Caches/lyric-rain` (on Windows: `Remove-Item -Recurse $env:LOCALAPPDATA\Programs\lyric-rain`)

## Use

```sh
lyric-rain                          # follow Spotify or Apple Music
lyric-rain --demo                   # a little built-in song, no music app needed
lyric-rain --theme tide             # sakura, ink, tide or matrix
lyric-rain --find "Artist - Title"  # check whether a song has lyrics
```

| Key | Action |
| --- | --- |
| `t` | Next theme |
| `[` / `]` | Nudge the lyrics a quarter-second earlier or later |
| `q`, `Esc` | Quit |

If a song only has plain lyrics without timing, lyric-rain spreads the lines evenly across the song. Instrumentals, and songs it can't find, get just the rain.

## Where the lyrics come from

Lyrics come from [LRCLIB](https://lrclib.net), a free, open lyrics database that needs no account. For each new song, lyric-rain sends LRCLIB the title, artist, album and length, and nothing else. It caches the answer in `~/Library/Caches/lyric-rain` so the same song is never fetched twice. The lyrics belong to their writers; lyric-rain only shows them on your screen while the song plays.

The demo song, *Paper Lanterns*, is original and was written for this project.

## How it works

- `Sources/Song.swift` asks the music app for the track and position through AppleScript, once a second, and only if Spotify or Music is already running. It also reads LRC timestamps and talks to LRCLIB.
- `Sources/Rain.swift` draws the half-width katakana rain, which dims around the lyric row so the words stay readable. Each letter starts at a random height and falls under gravity to land on its beat, with a short glow as it lands. When the line ends, the letters let go, fall, and stack up in the pool.

## Build

```sh
make            # .build/lyric-rain
make install    # ~/.local/bin/lyric-rain
make dist       # universal release package: dist/lyric-rain-macos.tar.gz
.\build.ps1 -Package   # Windows release package: dist\lyric-rain-windows-x64.zip
```
