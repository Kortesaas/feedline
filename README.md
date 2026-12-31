# Feedline

A Mac app that finds ATEM Streaming Bridges on the network and sends them video: a display, a window, a Syphon source such as Resolume Arena or HeavyM, a camera, or NDI.

Pick a bridge, press a source, press ON AIR. Every bridge has its own source, and you can cut or mix between sources while on air.

## Install

Needs macOS 14 and [Homebrew](https://brew.sh).

```sh
brew install srt x264 pkgconf
Scripts/build-app.sh
open build/Feedline.app
```

macOS asks for access to the local network, and to the screen or cameras once you use them. After each new build it asks again, unless the app is signed with a certificate. The script uses one called "Feedline Development" if you have it, or the one named in `FEEDLINE_SIGN_IDENTITY`.

## Sources

| Source | Notes |
|---|---|
| Displays and windows | |
| Extra Display | A second screen that exists only on the bridge, for example for a PowerPoint slide show. Appears in macOS as "Feedline". Uses a private macOS interface, so a macOS update may break it. |
| Syphon | Resolume Arena, HeavyM, MadMapper, and OBS with a Syphon plug-in |
| Cameras | Also capture cards and OBS Virtual Camera |
| NDI | Uses the NDI library of an installed program, such as [NDI Tools](https://ndi.video/tools/), Resolume or HeavyM |

## Keys

| Key | |
|---|---|
| 1–9 | Source |
| B | Fade to black |
| ⌘R | On air |

## Limits

- 1080p at 25, 30, 50, 59.94 or 60 frames per second.
- No sound. The bridge ignores a stream without audio, so Feedline sends silence.
- The bridge has to be reachable on your network. Streaming over the internet isn't supported.

## How it works

Pictures are mixed on the GPU, encoded with x264 and sent over SRT with the smallest buffer the bridge accepts. The bridge's decoder is particular. Of the encoder settings tried, Main profile with CABAC, one slice per frame and one reference frame came out clean; CAVLC, High profile and Apple's hardware encoder did not. `Sources/FeedlineCore/VideoEncoder.swift` has the details.

`feedline-probe` sends test pictures from the command line and prints what the bridge reports:

```sh
swift run -c release feedline-probe <bridge address>
```

Run the tests with `Scripts/test.sh`.

## License

[GPL 3.0](LICENSE). Other software used is listed in [THIRD-PARTY.md](THIRD-PARTY.md).

Feedline is not made by or connected with Blackmagic Design. ATEM is a trademark of Blackmagic Design.
