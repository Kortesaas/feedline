<p align="center"><img src="docs/switcher.png" alt="Feedline sending one of four sources to a Streaming Bridge" width="100%"></p>

# Feedline

Feedline is a Mac app that sends video to ATEM Streaming Bridges over the network. It finds the bridges, you pick a source and press ON AIR. The picture comes out of the bridge's HDMI and SDI.

A source can be a display, a window, a second screen made just for the bridge, Resolume Arena or another program with Syphon, a camera, or NDI. Every bridge has its own source, and you can cut or mix between sources while on air.

**[Download Feedline](https://github.com/Kortesaas/feedline/releases/latest)** for Macs with Apple silicon and macOS 15 or later. It's free and open source.

> This is an early version. So far it has been tested on one Mac with one Streaming Bridge, so try it before you use it at a show.

## Example setup

![A Mac at front of house sends Resolume and PowerPoint through two switches and a trunk to two Streaming Bridges on stage](docs/setup.svg)

The Mac, the switches and the bridges are connected by Ethernet, and one trunk carries everything to the stage. Bridge 1 shows Resolume on an LED wall while Bridge 2 sends the slides to a video switcher.

NDI from another computer goes through the Mac too, because the bridge can't receive NDI itself. Feedline has to keep running as long as you're on air.

## Install

1. Download the zip from [Releases](https://github.com/Kortesaas/feedline/releases/latest), open it and move Feedline to Applications.
2. Open Feedline. macOS says it can't check the app, because it isn't registered with Apple. Click Done.
3. Open System Settings > Privacy & Security, scroll down and click Open Anyway. You only do this once.

macOS then asks if Feedline may use the local network. Without that it can't find any bridges.

## Getting started

1. Open **Sources**. Double-click a source in the library to put it on a key. For displays, windows and cameras, macOS asks for permission first. After allowing screen recording, quit Feedline and open it again.
2. Go back to **Switcher** and select your bridge on the right.
3. Press the key of your source, then **ON AIR**.

![The Sources page with the library on the left and the keys on the right](docs/sources.png)

Bridges in the same network or VLAN show up by themselves. For any other bridge, click Add… and enter its address.

## Sources

| Source | Good to know |
|---|---|
| Displays and windows | Any screen or open window |
| Extra Display | A second screen that only exists for the bridge. macOS lists it as a display called "Feedline", so you can choose it for a PowerPoint slide show or move windows onto it. |
| Syphon | Resolume Arena, HeavyM, MadMapper, and OBS with a Syphon plug-in |
| Cameras | Webcams, capture cards and OBS Virtual Camera |
| NDI | Needs a program on the Mac that comes with NDI, such as [NDI Tools](https://ndi.video/tools/), Resolume or HeavyM |
| Bars | Colour bars with a clock, for testing |

## Switching

![The keys for sources, transition, fade to black and live stream](docs/keys.png)

Red means on air, green means selected but not on air. CUT changes the source at once, MIX fades over the time set under Rate.

| Key | |
|---|---|
| 1–9 | Source |
| B | Fade to black |
| ⌘R | On air |

## Limits

- 1080p at 25, 30, 50, 59.94 or 60 frames per second.
- No sound. The bridge ignores a stream without audio, so Feedline sends silence.
- Made for a wired local network. Streaming over the internet isn't supported.
- The Extra Display uses a private macOS interface, so a macOS update could break it.

## Build it yourself

You need [Homebrew](https://brew.sh) and the Xcode Command Line Tools.

```sh
brew install srt x264 pkgconf
Scripts/build-app.sh
open build/Feedline.app
```

macOS asks for permissions again after each new build, unless the app is signed with a certificate. The script uses one called "Feedline Development" if you have it, or the one named in `FEEDLINE_SIGN_IDENTITY`. `Scripts/package.sh` also makes the zip, and `Scripts/test.sh` runs the tests.

## How it works

Pictures are mixed on the GPU, encoded with x264 and sent over SRT with a very small buffer. The bridge's decoder is picky: of the encoder settings tried, Main profile with CABAC, one slice per frame and one reference frame came out clean. CAVLC, High profile and Apple's hardware encoder did not. The details are in [`VideoEncoder.swift`](Sources/FeedlineCore/VideoEncoder.swift).

`feedline-probe` sends test pictures from the command line and prints what the bridge reports:

```sh
swift run -c release feedline-probe <bridge address>
```

## License

[GPL 3.0](LICENSE). Other software used is listed in [THIRD-PARTY.md](THIRD-PARTY.md). The pictures on this page show made-up demo sources.

Feedline is not made by or connected with Blackmagic Design. ATEM is a trademark of Blackmagic Design.
