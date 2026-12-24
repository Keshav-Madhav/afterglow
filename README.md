<h1 align="center">Afterglow</h1>

<p align="center">A live wallpaper for macOS that follows your music.<br>
The cover of what's playing on your desktop and lock screen, its lyrics, and a light around the screen that moves
with the sound.</p>

https://github.com/user-attachments/assets/fac47162-abaf-4f30-b9ad-bacb6fc4c40c

<p align="center">Free and open source · macOS 15+ on Apple Silicon · no account, no tracking</p>

<p align="center"><img src="docs/desktop.jpg" width="860" alt="A desktop filled by a song's cover, a sunset over the sea, with a soft violet and orange light running around the screen edge and the notch"></p>

The cover of what's playing fills the desktop behind your icons and drifts slowly, and light in the cover's colours runs around the screen
edge: a soft glow all round, with a brighter patch that travels through it. How bright, thick and fast it is
follows the loudness: a faint patch in quiet parts, a band that swells on the beat when the music is full.
The Travel slider sets the mix, from an even glow to only the travelling patch. It goes around the camera notch, and around
the island of Vorssaint's notch app as it opens and closes. Without music, or with the Mac muted, there is no light at all and
nothing is drawn; a few seconds later your normal wallpaper is back. Up to 120 fps, 60 on battery.

## Get it

You need an Apple Silicon Mac with macOS 15 or later. Download
[Afterglow.zip](https://github.com/Keshav-Madhav/afterglow/releases/latest/download/Afterglow.zip) from the
[latest release](https://github.com/Keshav-Madhav/afterglow/releases/latest), unzip it, move Afterglow to your
Applications folder and open it. The first time, macOS says it can't check the app for malicious software, because
Afterglow isn't signed with a paid Apple developer certificate: open **System Settings ▸ Privacy & Security**, scroll
down, click **Open Anyway** and enter your password. You only see this once; from then on it keeps itself up to date.
With [Tidewall](https://tidewall.keshav-madhav.com) installed, its Add-ons page gets it for you.

Or build it from source, which takes under a minute, with the Xcode command-line tools (`xcode-select --install`):

    git clone https://github.com/Keshav-Madhav/afterglow.git
    cd afterglow
    ./build.sh install   # builds build/Afterglow.app, copies it to ~/Applications and starts it

It is signed ad-hoc with a fixed identity, so macOS keeps the sound permission across rebuilds. The catch: another
program on this Mac could claim the same identity and inherit that permission. Signing with your own certificate
closes that: `SIGN_ID="My Certificate" ./build.sh install`. A build of your own never updates itself.

Releases are made on the maintainer's Mac by `tools/release-local.sh X.Y.Z`, once `tools/test.sh` passes on the
release and development builds. `tools/release.sh X.Y.Z` hands them to GitHub Actions instead
(`.github/workflows/release.yml`), and refuses until the secrets it signs with exist (`tools/setup-secrets.sh`).

## Use

It lives in the menu bar (a small screen with a low sun in it). Works with any app that shows up in the
system's Now Playing: YouTube Music, Apple Music, Spotify, browsers. Its panel has Afterglow's switch and what's playing,
then a row each for the cover (on or off), the lyrics (a style, or Off) and the light (Off, Still, Flow or Beat), each
unfolding its fine-tuning; More holds the rest. When Bluetooth earbuds connect, it keeps the Mac's own microphone as
the input, so your music doesn't drop to call quality.

Browsers hand over small covers (150-544 px), and Firefox and Zen often none: when a page sends the same song
info twice, they remove the cover and never put it back ([why](docs/firefox-artwork-bug.md)). So Afterglow looks
the original up at Apple. A song with no cover anywhere (a release that is only on YouTube, say) gets one made on
your Mac: a dusk over the sea in colours of its own, the same for every song of one album, so it still shows its
title and lyrics. Videos get the light only: no thumbnail on your desktop, and no light for the previews YouTube plays
as you hover.

Lyrics land on the cover as they are sung, in nine styles: Words, Lines, Path (a line runs from word to word and
the view follows it), Stars, Web, Wall, Stack, Code and Chat. Shuffle gives every song its own. The panel sets their
size (60 to 150%), their weight (Bold as designed, Regular or Light) and how much they move (Lively as designed, Calm,
or Fade, where words simply fade in), for every style at once.

**Full Screen** (in the panel, also while Afterglow is switched off) puts the song on one display with nothing else:
the cover as the desktop draws it, big lyrics in the middle (a light cover is darkened behind them just enough for white
words to read), the light round the edge and the notch, and three pieces of macOS glass along the bottom: the song, its
playback with where it is (drag it to move through the song, when the player lets it), and the lyrics' style with the
way out. It opens on the display with the pointer, or comes to the front if it's already up. The glass and the pointer
go after 2.5 s of stillness and come back when you move the mouse, but stay while VoiceOver is on or a control has the
keyboard's focus. Space plays or pauses, ← and → skip, L turns the lyrics on or off, Esc or F leaves; the first time,
a hint says so. While it's up the desktop under
it rests, the display stays awake while music plays, and with nothing playing it says so, quietly.

While the Mac is locked it shows the cover, the light, lyrics, a clock and a small player. Touch the Mac and
your picture and name appear; start typing and it opens over the system's password field. It never takes
the keyboard, and never changes your wallpaper settings.

## With Tidewall

[Tidewall](https://tidewall.keshav-madhav.com) is a live wallpaper that flows around your windows, and Afterglow is
its first add-on: installed on its own, or from Tidewall's Add-ons page. Tidewall starts it with itself and shows all
its settings on Afterglow's page in Tidewall's Settings (from `Resources/TidewallAddon.json`); a change on either
side shows on both, and Afterglow stays the only one that writes its settings. Tidewall's menu can carry Afterglow's
controls instead of a second icon ("Tidewall only", the default; "Both icons" keeps Afterglow's own). Afterglow's icon
comes back the moment Tidewall quits. Tidewall can also open Full Screen (the action `fullscreen`, which the manifest's
`actions` lists for its menu). The messages are distributed notifications, described in `Sources/Addon.swift`
and Tidewall's `docs/ADDONS.md`; they carry only settings, never what's playing.

Afterglow draws just above Tidewall's wall and below
your icons, so without music the wall shows as usual. While a cover is fully up it hides
the wall, and says so: the distributed notification `app.afterglow.covers` carries the hidden screens' display ids
(`displays`, empty when none) and how many seconds that holds (`for`; renewed every 10 s). Tidewall (from its next
version) rests those screens as if behind a full-screen app, and is drawing again before the cover has faded. Only display ids are sent.

## What it costs

With nothing playing (and no cover kept up) it costs nothing: no frames, no timers, and no window above the others (a
window there is told of every move of the pointer, even a transparent one), so it never wakes; the full-size frames are
let go too. While it plays, a layer with nothing to show isn't drawn, and a frame that would look exactly like the one on
show isn't drawn again (a Still picture while lyrics are sung over it).

## What it can see

- **The sound your Mac plays** (System Audio Recording Only), to find the beat. Never the microphone.
  Nothing is stored. Without it everything works except beat sync.
- **What's playing** (title, artist, cover), also while Afterglow is switched off, so its panel can still pause it
  (nothing is looked up or drawn then). Since macOS 15.4 only Apple-signed programs may ask for
  this, so the app starts `/usr/bin/perl` with the small library in `Helper/nowplaying.m`. This uses a
  private macOS framework, so a future macOS update could break it. The playback buttons go the same way.
- **When the Mac was last touched** (only how long ago), to open the lock screen cover.
- **The network, for three things**, each with a switch in the panel. No account, cookie or identifier; ordinary
  videos are not looked up.
  - Covers (`CoverFinder.swift`): a song's title and artist go to Apple's public search, the cover comes back.
  - Lyrics (`Lyrics.swift`): title, artist, album and length go to lrclib.net, a free community database. It times
    lines; the words inside a line are estimated: spread over most of it, with the last word held. *Word speed* in the menu changes that. It often has a song many times over, some timed to another
    recording, so the timing most versions agree on is used.
  - Updates (`Update.swift`, *Check for updates automatically* under More): at launch and every 6 hours it reads
    `update.json` from this repository's latest GitHub release, sending nothing but its version in the User-Agent. A
    new version is used only if its signature checks out against the key built into the app (Ed25519; only its private
    half can sign a release). It downloads, is checked again (size, SHA-256, bundle id, version, code
    signature) and swaps itself in while you're away: the screen locked or asleep and nothing playing. If it doesn't
    come up, the previous copy is put back. Builds of your own (`./build.sh`) never update themselves.
- **Apple's upscaler model**, which macOS downloads once. It redraws covers that have no large original, on this Mac
  (macOS keeps its compiled copy in `~/Library/Caches/app.afterglow`).

## Parts

| File | Does |
|---|---|
| `Resources/Shaders.metal` | the look: cover, mirrored sides, light |
| `Sources/Scene.swift` | everything that moves, and when |
| `Sources/Audio.swift` | listens, finds levels, beats and quiet parts |
| `Sources/Notch.swift` | the notch, Vorssaint's island, spring motion |
| `Sources/CoverFinder.swift` | finds the original cover at Apple |
| `Sources/MadeCover.swift` | makes a cover for a song that has none |
| `Sources/Lyrics.swift` | finds and times lyrics |
| `Sources/LyricsView.swift`, `LyricsScenes.swift` | the lyric styles |
| `Sources/Upscaler.swift` | enlarges small covers on this Mac |
| `Sources/Artwork.swift`, `Palette.swift` | cover to textures, depth and colours |
| `Sources/NowPlaying.swift`, `Helper/` | what's playing |
| `Sources/Windows.swift` | desktop windows, and when each layer draws or rests |
| `Sources/Neighbours.swift` | tells Tidewall which screens the cover hides |
| `Sources/Addon.swift` | Afterglow as a Tidewall add-on: settings from Tidewall, its menu, the icon |
| `Sources/Update.swift`, `tools/update-sign.swift` | signed updates from GitHub releases |
| `Resources/TidewallAddon.json` | what Tidewall's Add-ons page shows: every setting, its words and ranges |
| `Sources/Panel.swift`, `Dropdown.swift` | settings panel and the window it opens in |
| `Sources/LockScreen.swift` | lock screen cover, clock and player (private window-server calls) |
| `Sources/FullScreen.swift` | Full Screen: its window, keys and glass controls |
| `Sources/Ember.swift`, `assets/icon/` | Afterglow's own colours (Ember), its menu-bar glyph, and the icon's sources |
| `Sources/Check.swift` | `Afterglow --check ...` for testing |

`Experiments/` is not part of the app: `Voice.swift` follows the singer by isolating the voice, and needs tuning on
more real songs before it is better than the simple rule.

Testing and the rules a change has to keep are in [CONTRIBUTING.md](CONTRIBUTING.md); security reports go through
[SECURITY.md](SECURITY.md).

## Credits

- Timed lyrics come from [LRCLIB](https://lrclib.net), a free community database, and covers from Apple's public
  search.
- Letting the Apple-signed `/usr/bin/perl` load a helper to read Now Playing is the approach published by
  [mediaremote-adapter](https://github.com/ungive/mediaremote-adapter).
- The look was inspired by [Lumn](https://www.trylumn.xyz/) and its lyrics app Verci. Afterglow is written from
  scratch, with no code or assets from either.

## License

[GNU GPL version 3](LICENSE). See [NOTICE](NOTICE).

## Remove

Quit it from its panel, delete `~/Applications/Afterglow.app` and `~/Library/Caches/app.afterglow`, and run
`defaults delete app.afterglow`. If you turned on Open at login, turn it off in the panel first. (Before 1.1 Afterglow
was `local.afterglow`: its first launch as 1.1 copies those settings over and leaves the old ones, which
`defaults delete local.afterglow` and `~/Library/Caches/local.afterglow` remove.)
