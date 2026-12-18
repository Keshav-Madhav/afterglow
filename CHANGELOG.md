# Changelog

Each release's section is its notes on GitHub and in the update itself (`tools/release.sh` needs one).

## [1.2.0]

- **Full Screen.** The song on one display and nothing else: its cover as the desktop draws it, the lyrics, the light
  round the edge, the song's name and its controls. Full Screen in the panel (⌃⌘F while it's open) opens it on the
  display with the pointer; Esc or F leaves. The controls and the pointer go after 2.5 s of stillness and come back with
  the mouse. Space plays or pauses, ← and → skip, L turns the lyrics on or off, and the lyrics' style is one click away.
  Drag the progress line to move through the song, where the player lets it.
- Five layouts for it, under More: Cinematic, Glass (macOS glass controls along the bottom, mirrored), Clock (the lock
  screen's look, spread out), Split (the cover beside the lyrics) and Minimal (only the lyrics).
- While it's up, the desktop under it rests and Tidewall is told that screen is covered; the display stays awake while
  music plays. It shows the cover even with Cover as wallpaper off, and keeps it up while paused.
- Tidewall can open it too: the add-on action `fullscreen`, listed in the manifest's new `actions`.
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
