# Contributing to Afterglow

Thanks for wanting to help. Afterglow is small: Swift and Metal, one file per concern in `Sources/`, the look in
`Resources/Shaders.metal`, and a tiny Objective-C helper in `Helper/`. No package manager, no dependencies, no build
system beyond `swiftc`.

## Getting started

Needs an Apple Silicon Mac with macOS 15 or later, and the Xcode command-line tools (`xcode-select --install`).

```sh
./build.sh            # build/Afterglow.app
./build.sh install    # also copies it to ~/Applications and starts it
```

The shader is compiled when the app starts, so a change to `Shaders.metal` needs only a rebuild of the bundle.

## Testing without touching your desktop

`Afterglow --check ...` runs from the built app (`build/Afterglow.app/Contents/MacOS/Afterglow --check ...`). These
draw off screen or just compute, so they never disturb what you're doing:

| check | what it does |
|---|---|
| `render <cover> <out.png> [key=value ...]` | draws one frame to a file (`notch=190`, `head=`, `volume=`, `travel=`, ...) |
| `film <cover or none> <sound> <seconds>` | runs the whole scene over a sound file, off screen, and writes raw BGRA frames to stdout, for ffmpeg |
| `words`, `position`, `songs` | lyric word timing, song position through pauses and late reports, what counts as a song |
| `nowplaying`, `earbuds` | the helper's lines read however a flag is written; when earbuds that macOS made the input get the Mac's microphone instead |
| `beats`, `song <file>...` | the beat finder on made-up music, or on your own sound files |
| `lettering <seconds> <out.png>` | draws a made-up song's lyrics at that moment, in the style and lettering of `-lyricsStyle`, `-lyricsSize`, `-lyricsWeight`, `-lyricsMotion` |
| `manifest` | `Resources/TidewallAddon.json` against `Settings.swift`: every key, kind, range, default and word |
| `addon` | a pretend Tidewall drives a test copy (`-addonID testglow`, switched off, settings of its own) through hello, set and action, and reads its state back; its icon shows for moments |
| `shots <folder>` | draws the panel off screen in each state, light and dark, with an `index.html` |
| `move` | the 1.1 move of settings from `local.afterglow`, on scratch domains |
| `light` | the light in Beat on made-up time, through a tap that hears, goes deaf, fails and hears again: it never goes out while a song plays, the tap is tried again for as long as it plays (2 s, 4 s, 8 s … every 30 s) and at once after a wake, it crossfades between Flow's pace and the music, and nothing lights up with nothing playing |
| `colours` | makes test covers (grey, washed-out dark, vivid red, deep blue, warm brown, two made ones) and checks the lyrics' colours: white on a grey cover, and only hues a cover has |
| `fullscreen` | opens Full Screen in a window far outside every display, with an invented song: the desktop under it resting, the controls and pointer going after 2.5 s of stillness and coming back with the mouse, its keys, a seek, and every way out (the desktop draws again). It never takes the keyboard or hides your pointer |
| `fullscreen-shots <folder>` | draws Full Screen at 2560×1600 with the real renderer (a made cover, an invented song and lines), controls shown and gone, on a dark and a light cover, and with nothing playing, with an `index.html` and the lyric colours' before-and-after strip (`-strip NO` without it, `-shotStyle Lines` for another lyric style). Off screen macOS draws no glass, so there it's drawn from the picture behind |
| `preview <out.jpg> [album]` | draws `Resources/Preview.jpg`, the picture Tidewall's catalogue shows: a made cover, invented lines, the light (nothing real) |
| `update` | update signatures; `tools/update-test.sh` adds a signed test release fetched, checked and staged, tampered ones refused, and the install helper's swap and roll-back on copies |

`tools/test.sh` runs those that need nothing but the app (no song, sound file or network) on a release build, as it
ships, and on a development build, with a table of what passed; any FAIL fails it, a SKIP (no Metal device) doesn't. `--all` adds `addon`, whose test copy
shows its icon for moments, and the release scripts run it that way. GitHub runs it on every push and pull request
(`.github/workflows/test.yml`).

The offline checks keep their settings in a scratch domain (`app.afterglow.check`), never in yours. Testing the Tidewall
messages by hand: never send `app.tidewall.addon.set` or `.action` with the id `afterglow` while your own Afterglow
runs; start a test copy with `-addonID` and another id, and `-enabled NO`.

Others need something playing, or act on your Mac: `settings` switches every setting live and puts them back (play
something first; it needs the desktop visible or `-drawHidden YES`, and it saves the values it started with, launch
arguments included), `buttons` presses the player's playback buttons, `panel` and `lock <cover>` open a window for a
few seconds, `notch` watches the notch, and `align` and `clicks` listen to what's playing. `tap` stops, starts and
reopens the real audio tap 200 times while sound comes in, and fails if it ever hangs (with nothing playing it skips). The header of
`Sources/Check.swift` lists them all.

Launch arguments override settings for one run without saving them, e.g. `-enabled YES -motion Still -lyrics NO`.
`-testSound <file> -testSoundAt <unix time>` feeds a sound file as if it were heard, without the sound permission (the
time must be past); `-testTrack "<title>|<artist>"` stands in for what's playing (SIGUSR2 pauses and resumes it);
`-testSpeaker 1` for the Mac's volume; `-testDeafFrom <unix time> -testDeafTo <unix time>` makes the tap (or the test
sound) go deaf as after a sleep, until it's opened again after `to`; and
`-trace <file>` writes the scene's state 20 times a second (`-traceEvery <seconds>` for fewer): one tab-separated row
in the order of `Scene.snapshot`, ending with how loud the Mac plays, the bass, the beat swell, the beats heard, the
output delay, how many screens show the lyrics and how many times the tap was opened again.

## What a change has to keep

- **Nothing new leaves the Mac.** The network is used for covers and lyrics only, each behind a switch. No analytics,
  no crash reporting, no identifiers. A new kind of request needs its own switch and a line in README.md.
- **Idle costs nothing.** With nothing playing there are no frames, no timers and no window above the others. Measure
  wakeups with `proc_pid_rusage` (package-idle plus interrupt wakeups), not `top`'s IDLEW column.
- **Zero visible change from an optimisation.** Compare frames, not impressions: `render`, `film`, or a trace.
- **Never change the user's wallpaper settings**, and never take the keyboard on the lock screen.
- **Never play sound** in a test unless the person running it asked for it.

## Style

Four-space indents. Comments say why, in plain sentences. Keep each file about one thing, and name things for what
they do on screen. Before a pull request, run `tools/test.sh`: both builds with no warnings, and the offline checks on each.
