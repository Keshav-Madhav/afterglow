# Changelog

Each release's section is its notes on GitHub and in the update itself (`tools/release.sh` needs one).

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
