# Nook

A free, open-source notch island for MacBooks. It shows what Spotify is playing, lets
you play, pause, skip, scrub and change volume from the notch, and pops up when your
AirPods connect, with their battery.

No Spotify API key, no account, nothing to buy. Nook talks to the Spotify app on your
Mac through Apple Events, the same way AppleScript does.

> Work in progress. Full README with install steps and screenshots lands with v0.1.

## Build

Needs macOS 14+ and Swift 6 (Xcode or just the Command Line Tools).

```bash
./scripts/bundle.sh      # -> dist/Nook.app
./scripts/test.sh        # unit tests
```

## License

MIT
