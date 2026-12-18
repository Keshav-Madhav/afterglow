# Firefox/Zen on macOS: the song cover disappears from Now Playing and does not come back

A draft bug report. Nothing has been sent. To report it, file it in Mozilla's Bugzilla, probably under
**Core › Audio/Video: Playback** (media session and media keys live there). Zen only repackages Firefox here,
so the fix belongs in Firefox.

**Seen with:** Zen 1.26b (Gecko 162.0), macOS 27.2.1, YouTube Music (music.youtube.com).

## What happens

Play music on YouTube Music. Every so often the cover vanishes from macOS Now Playing (Control Center, the lock
screen, apps that read Now Playing) while the title and artist stay correct. It does not come back until the
page shows a different picture.

## Why

The code is `MediaHardwareKeysEventSourceMacMediaCenter::SetMediaMetadata` in
`widget/cocoa/MediaHardwareKeysEventSourceMacMediaCenter.mm`. It remembers the last picture it gave
macOS in `mCurrentImageUrl`, and skips a picture whose address matches.

1. The page sets the song's metadata. The picture loads, the cover goes to macOS, and `mCurrentImageUrl` = A.
2. The page sets the same metadata again, as YouTube Music often does. `SetMediaMetadata` runs before the picture
   has been fetched again, so no entry has `mDataSurface` and every one is skipped. `remove` stays `true` and
   the cover is **removed** from `nowPlayingInfo`, but `mCurrentImageUrl` **still says A**.
3. The picture finishes loading and `SetMediaMetadata` runs again. The address is A, so it logs
   "Artwork image url did not change.", sets `remove = false` and puts nothing back. macOS has no cover.

With `MOZ_LOG=MediaControl:5` you can see "Artwork image url did not change." right after the
cover was removed.

## Fix

Forget the address when the cover is removed:

```diff
   if (remove) {
     [nowPlayingInfo removeObjectForKey:MPMediaItemPropertyArtwork];
+    mCurrentImageUrl.Truncate();
   }
```

(`Close()` already clears it the same way.)

## How it was found

While building Afterglow, a wallpaper that shows the Now Playing cover. Afterglow now works around it by looking the
cover up itself when a browser drops it.
