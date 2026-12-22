# Changelog

Each release's section is its notes on GitHub and in the update itself (`tools/release.sh` needs one).

## [1.2.4]

- **Videos get the light only.** A YouTube video, a podcast or anything else that isn't clearly music no longer puts
  its thumbnail on your desktop: your own wallpaper stays, and the light runs in the video's colours. Songs keep the
  cover, lyrics and light as before, and so do music videos Afterglow can tell apart: official, lyric and
  "Artist - Song" videos, and songs with a featured artist (now with or without "ft.").
- Hovering over videos on YouTube no longer lights anything up. A video's light waits until it has played for 2
  seconds, and on Beat until it makes a sound; the previews YouTube plays under the pointer are muted.

## [1.2.3]

- **Fixed: Bluetooth earbuds playing your music at call quality.** When earbuds connect, macOS makes them the Mac's
  microphone as well, and some then come up in call mode: mono and muffled, and the light can't hear the music at all.
  Now, when earbuds connect and macOS picks them as the input, Afterglow sets the Mac's own microphone instead, and
  they stay in music quality. It leaves them alone during a call, and when you choose them as the input yourself.
  More → Keep earbuds in music quality turns this off.
- If your earbuds end up in call mode anyway, the panel says why, with a button that sets the Mac's microphone.

## [1.2.2]

- **Fixed: the light no longer disappears after a pause, a sleep, a lock or a change of speakers.** With the light on
  Beat, it could go out for good while music played, until Afterglow was started again: stopping the part that listens
  could leave it stuck. It can't get stuck any more, it listens again when the Mac wakes or unlocks, and it keeps trying
  for as long as a song plays (less and less often, every 30 s at most).
- While it can't hear the music, or the song goes silent, the light doesn't go out: it moves at its own pace, as Flow
  does, and eases back into the beat as soon as it hears it. With nothing playing there is still no light at all.

## [1.2.1]

- **Fixed: Afterglow 1.2.0 never saw what was playing,** so no cover, lyrics or light appeared for any song. The part
  that reads what's playing wrote one detail in a form the app rejected, and the app then ignored everything it said.
  It writes it correctly again, and the app now reads each detail on its own, so one odd detail can never hide a song.

## [1.2.0]

- **Full Screen.** The song on one display and nothing else: its cover as the desktop draws it, big lyrics, the light
  round the edge, and three pieces of macOS glass along the bottom (the song, its playback, the lyrics' style). Full
  Screen in the panel opens it on the display with the pointer (or brings it to the front), also while Afterglow is
  switched off; Esc or F leaves. The glass and the pointer go after 2.5 s of stillness and come back with the mouse;
  they stay while VoiceOver is on or a control has the keyboard's focus. Space plays or pauses, ← and → skip, L turns
  the lyrics on or off, and the first time a hint says so. Drag the progress line to move through the song, where the
  player lets it; with VoiceOver, adjust it by 10 s. A light cover is darkened behind the lyrics so they read.
- While it's up, the desktop under it rests and Tidewall is told that screen is covered; the display stays awake while
  music plays. It shows the cover even with Cover as wallpaper off, and keeps it up while paused.
- Tidewall can open it too: the add-on action `fullscreen`, listed in the manifest's new `actions`.
- **A new look: Ember.** A new icon (a screen lit round its edge, a low red sun inside) and menu-bar glyph, the panel's
  switches in Ember's red (they're Afterglow's own now: macOS drew them grey), and the panel, Full Screen and the lock
  screen's player in Ember's reds instead of the system's accent. Nothing in Afterglow's own colours is purple any more:
  the light before any cover, and your own colours to start with, are Ember's glow and burnt orange.
- **Lyrics take the cover's colour, always.** A cover with little colour (dark, washed out) gave every song the same
  warm yellow words; now they're tinted with the cover's own faint hue, and a grey cover gets white. Code's last word
  is a tint of the cover's colour too, not a fixed peach.

## [1.1.0]

- **Works with Tidewall.** Tidewall finds Afterglow, starts it with itself, and shows every one of its settings on
  Afterglow's own page in Tidewall's Settings. Tidewall's menu can carry Afterglow's controls instead of a second icon
  ("Tidewall only", Tidewall's default): Afterglow's icon comes back by itself the moment Tidewall quits. Without
  Tidewall, Afterglow works exactly as before.
- **A tidier panel.** Afterglow's switch and what's playing first, then one row each for the cover, the lyrics and the
  light, each with one control (lyrics: a style or Off; light: Off, Still, Flow or Beat) and its fine-tuning folded
  under it. Sliders say their values in words. The light can now be switched off on its own.
- Lyrics settings: *Lettering* is now *Weight*, *Timing* is *Sync*, *Word speed* is *Pace* and *Word motion* is
  *Animation*.
- Switched off, the panel still shows the playback buttons while something plays, so you can pause it.
- Opening Afterglow again from Finder or Spotlight while it runs opens its panel.
- **Updates by itself.** Afterglow checks its GitHub releases at launch and every 6 hours, takes only an update signed
  with its own key, and installs it while you're away. *Check for updates automatically* is under More.
- Afterglow is now `app.afterglow` (it was `local.afterglow`): your settings come over by themselves, and macOS asks once
  more for the sound permission.
