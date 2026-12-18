# Afterglow

A live wallpaper for macOS that follows your music. The cover of what's playing fills the desktop
behind your icons and drifts slowly, and light in the cover's colours runs around the screen
edge: a soft glow all round, with a brighter patch that travels through it. How bright, thick and fast it is
follows the loudness: a faint patch in quiet parts, a band that swells on the beat when the music is full.
The Travel slider sets the mix, from an even glow to only the travelling patch. It goes around the camera notch, and around
Vorssaint's island as it opens and closes. Without music, or with the Mac muted, there is no light at all and
nothing is drawn; a few seconds later your normal wallpaper is back. Up to 120 fps, 60 on battery.

With nothing playing (and no cover kept up) it costs nothing: no frames, no timers, and no window above the others (a
window there is told of every move of the pointer, even a transparent one), so it never wakes; the full-size frames are
let go too. While it plays, a layer with nothing to show isn't drawn, and a frame that would look exactly like the one on
show isn't drawn again (a Still picture while lyrics are sung over it).

**With [Tidewall](https://github.com/Keshav-Madhav/tidewall).** Afterglow draws just above Tidewall's wall and below
your icons, so without music the wall shows as usual and the light runs over it. While a cover is fully up it hides
the wall, and says so: the distributed notification `app.afterglow.covers` carries the hidden screens' display ids
(`displays`, empty when none) and how many seconds that holds (`for`; renewed every 10 s). Tidewall rests those screens
as if behind a full-screen app, and is drawing again before the cover has faded. Only display ids are sent.

Written from scratch after looking at how [Lumn](https://www.trylumn.xyz/) behaves. No Lumn code or assets.

## Use

It lives in the menu bar (the filled rectangle). Works with any app that shows up in the
system's Now Playing: YouTube Music, Apple Music, Spotify, browsers.

Browsers hand over small covers (150-544 px), and Firefox and Zen often none: when a page sends the same song
info twice, they remove the cover and never put it back. So Afterglow looks the original up at Apple.

Lyrics land on the cover as they are sung, in nine styles: Words, Lines, Path (a line runs from word to word and
the view follows it), Stars, Web, Wall, Stack, Code and Chat. Shuffle gives every song its own.

While the Mac is locked it shows the cover, the light, lyrics, a clock and a small player. Touch the Mac and
your picture and name appear; start typing and it opens over the system's password field. It never takes
the keyboard, and never changes your wallpaper settings.

## Build

    ./build.sh           # build/Afterglow.app
    ./build.sh install   # also copies it to ~/Applications and starts it

Needs Xcode. It is signed ad-hoc with a fixed identity, so macOS should keep the sound permission across
rebuilds. The catch: another program on this Mac could claim the same identity and inherit that
permission. Signing with your own certificate closes that: `SIGN_ID="My Certificate" ./build.sh install`.

## What it can see

- **The sound your Mac plays** (System Audio Recording Only), to find the beat. Never the microphone.
  Nothing is stored. Without it everything works except beat sync.
- **What's playing** (title, artist, cover). Since macOS 15.4 only Apple-signed programs may ask for
  this, so the app starts `/usr/bin/perl` with the small library in `Helper/nowplaying.m`. This uses a
  private macOS framework, so a future macOS update could break it. The playback buttons go the same way.
- **When the Mac was last touched** (only how long ago), to open the lock screen cover.
- **The network, for two things**, each with a switch in the panel. No account, cookie or identifier; nothing is
  kept on disk; ordinary videos are not looked up.
  - Covers (`CoverFinder.swift`): a song's title and artist go to Apple's public search, the cover comes back.
  - Lyrics (`Lyrics.swift`): title, artist, album and length go to lrclib.net, a free community database. It times
    lines; the words inside a line are estimated: spread over most of it, with the last word held. *Word speed* in the menu changes that. It often has a song many times over, some timed to another
    recording, so the timing most versions agree on is used.
- **Apple's upscaler model**, which macOS downloads once. It redraws covers that have no large original, on this Mac.

## Parts

| File | Does |
|---|---|
| `Resources/Shaders.metal` | the look: cover, mirrored sides, light |
| `Sources/Scene.swift` | everything that moves, and when |
| `Sources/Audio.swift` | listens, finds levels, beats and quiet parts |
| `Sources/Notch.swift` | the notch, Vorssaint's island, spring motion |
| `Sources/CoverFinder.swift` | finds the original cover at Apple |
| `Sources/Lyrics.swift` | finds and times lyrics |
| `Sources/LyricsView.swift`, `LyricsScenes.swift` | the lyric styles |
| `Sources/Upscaler.swift` | enlarges small covers on this Mac |
| `Sources/Artwork.swift`, `Palette.swift` | cover to textures, depth and colours |
| `Sources/NowPlaying.swift`, `Helper/` | what's playing |
| `Sources/Windows.swift` | desktop windows, and when each layer draws or rests |
| `Sources/Neighbours.swift` | tells Tidewall which screens the cover hides |
| `Sources/Panel.swift`, `Dropdown.swift` | settings panel and the window it opens in |
| `Sources/LockScreen.swift` | lock screen cover, clock and player (private window-server calls) |
| `Sources/Check.swift` | `Afterglow --check ...` for testing |

`Experiments/` is not part of the app: `Voice.swift` follows the singer by isolating the voice, and needs tuning on
more real songs before it is better than the simple rule.

## Remove

Quit it from its panel, delete `~/Applications/Afterglow.app`, and run `defaults delete local.afterglow`.
