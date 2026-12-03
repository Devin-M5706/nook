# Shipping Nook to the Mac App Store

The App Store edition is built with `-DAPP_STORE` by `scripts/bundle-appstore.sh`. It is
sandboxed, universal (arm64 + x86_64) and leaves out everything the App Store doesn't allow:

| Feature | Direct download | App Store edition |
|---|---|---|
| Spotify now playing and controls | Yes | Yes |
| AirPods connect toast | Yes | Yes |
| AirPods battery levels | Yes (private Bluetooth API) | No |
| Knock to switch tabs | Yes (motion sensor) | No (swipe, hotkey and tab dots still work) |
| Claude Code tab | Reads `~/.claude` directly | After you choose the folder once |

CI builds this edition on every PR and fails if a private API string appears in it.

## One-time setup

1. **Apple Developer Program** ($99/year): https://developer.apple.com/programs/enroll/
2. **Transporter** (free, Mac App Store) to upload builds. Xcode is not needed.
3. **Bundle ID**: in Certificates, Identifiers & Profiles, register an explicit App ID
   `io.github.devin-m5706.nook` (macOS).
4. **Certificates**: create an *Apple Distribution* and a *Mac Installer Distribution*
   certificate, and install both in the login keychain.
5. **Provisioning profile**: *Mac App Store Connect* distribution profile for that App ID.
6. **App Store Connect**: New App → macOS, the bundle ID above, SKU `nook-macos`.

## Build and upload

```bash
NOOK_ICON=~/.nook/AppIcon.icns \
NOOK_PROFILE=~/Downloads/Nook_App_Store.provisionprofile \
NOOK_APP_IDENTITY="Apple Distribution: <Name> (<TEAMID>)" \
NOOK_PKG_IDENTITY="3rd Party Mac Developer Installer: <Name> (<TEAMID>)" \
  ./scripts/bundle-appstore.sh 0.2.2 1
```

Open `dist/appstore/Nook.pkg` in Transporter and deliver it. Raise the build number (the
second argument) for every upload.

## Listing

**Name**: Nook — must be unique across the App Store, so App Store Connect will tell you
at once if it's taken. Fallback: "Nook: Notch Island".

**Subtitle** (30 chars): `Spotify and AirPods in the notch`

**Category**: Utilities (secondary: Music) · **Price**: Free · **Age rating**: 4+

**Keywords** (100 chars):
`notch,dynamic island,spotify,menu bar,now playing,airpods,music,claude,controls,widget`

**Promotional text**:
> Your MacBook's notch, finally useful: what's playing, one hover away.

**Description**:
> Nook turns the notch on your MacBook into a small, live island.
>
> Hover over it to see what Spotify is playing, with the album cover, progress, and play,
> skip, shuffle, repeat and volume controls. Move away and it shrinks back to a slim pill
> with the cover on one side and a level meter on the other.
>
> When your AirPods connect, Nook says so in the notch.
>
> If you use Claude Code, a second tab shows your token usage for today and the current
> five-hour window, and which sessions are working. Swipe on the island or press the
> hotkey to switch tabs.
>
> Nook is free and open source, collects no data, and has no accounts or ads.

**Support URL**: https://github.com/Devin-M5706/nook/issues
**Marketing URL**: https://github.com/Devin-M5706/nook
**Privacy policy URL**: https://github.com/Devin-M5706/nook/blob/main/docs/privacy.md

**App Privacy**: Data Not Collected.

**Screenshots**: 16:10 at 2880×1800 (or 2560×1600, 1440×900, 1280×800). 1–10 of them.

## Notes for App Review

> Nook shows an island at the top centre of the built-in display, around the camera notch.
> Hover over it to expand it. It also has a menu bar icon for Settings.
>
> Spotify: Nook controls Spotify through Apple Events (the
> com.apple.security.temporary-exception.apple-events entitlement for com.spotify.client).
> Spotify offers no other local API for now-playing information and playback control, and
> the exception is limited to that one app. macOS asks the user's permission the first time.
> To test, open Spotify, play any track, then hover over the notch.
>
> Claude tab: shows local usage for the Claude Code command-line tool. It reads only files
> in a folder the user chooses (read-only, security-scoped bookmark). Without that folder
> the tab says how to choose it: Settings → Claude Code → Choose folder….
>
> Network: Nook only downloads album artwork from the image link Spotify provides.
> No data is collected.
