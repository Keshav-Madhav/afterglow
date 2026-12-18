# Security

Afterglow reads what your Mac is playing (title, artist, cover) through a private macOS framework, listens to the
sound your Mac plays (System Audio Recording Only, never the microphone) to find the beat, and reads how long ago the
Mac was last touched, for the lock screen. Nothing it hears or reads is stored or sent anywhere.

Its only network requests are the three in README.md, each behind a switch: a song's title and artist to Apple's public
search for its cover, title, artist, album and length to lrclib.net for timed lyrics, and the update check, which reads
`update.json` from this repository's latest GitHub release. No account, cookie or identifier is sent. An update is used
only if it carries a valid Ed25519 signature from Afterglow's release key (`Updater.publicKey` in `Sources/Update.swift`;
the private half is a secret of the release workflow); a signature problem is a security problem, so report it as one.

If you find a security problem (for example a way for another program to use Afterglow's sound permission, or to make
it send something it shouldn't), please **don't open a public issue**. Use GitHub's
[private vulnerability reporting](../../security/advisories/new) for this repository instead, with steps to reproduce.
You'll get a reply within a week.

## Known limits

- **Ad-hoc signing.** `build.sh` signs the app ad-hoc with a fixed requirement (`identifier "app.afterglow"`), so
  macOS keeps the sound permission across rebuilds. Another program on the same Mac could claim that identifier and
  inherit the permission. Sign with a certificate of your own to close that: `SIGN_ID="My Certificate" ./build.sh`.
- **Private frameworks.** Since macOS 15.4 only Apple-signed programs may ask what's playing, so Afterglow starts
  `/usr/bin/perl` with its small helper library (`Helper/nowplaying.m`). The lock screen uses private window-server
  calls. A macOS update can break either; neither gives Afterglow more access than it asks for.
