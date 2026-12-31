<p align="center"><img src="docs/logo.png" alt="" width="128"></p>

<h1 align="center">Feedline</h1>

<p align="center">Feedline is a Mac app that sends video to ATEM Streaming Bridges over the network.</p>

<p align="center"><img src="docs/screens.png" alt="The Switcher page, and below it the multiview editor, the sources and the remote control in a browser" width="100%"></p>

Feedline finds the bridges, you pick a source and press ON AIR. The picture comes out of the bridge's HDMI and SDI outputs. NDI sources can bring their sound along.

A source can be a display, a window, a second screen made just for the bridge, Resolume Arena or another program with Syphon, a camera, NDI, a picture or a test pattern. Every bridge has its own source, and you can cut or mix between sources while on air. A multiview puts several sources into one picture. You can also switch from a browser, a Stream Deck or Companion.

**[Download Feedline](https://github.com/Kortesaas/feedline/releases/latest)** for Macs with Apple silicon and macOS 15 or later. It's free and open source.

> This is an early version. So far it has been tested on one Mac with one Streaming Bridge, so try it before you use it at a show.

## Example setup

![A Mac at front of house sends Resolume and PowerPoint through two switches and a trunk to two Streaming Bridges on stage](docs/setup.svg)

- The Mac at front of house runs Resolume, PowerPoint and Feedline.
- It's plugged into a network switch. One cable, the trunk, connects that switch to the one on stage, so both bridges get their picture over the same cable.
- Bridge 1 shows Resolume on the LED wall. Bridge 2 sends the slides to a video switcher.
- The camera and the second PC aren't on air. They're ready as further sources, and either bridge can change to them at any time.

Everything goes through the Mac, including NDI from another computer, because the bridge can't receive NDI itself. If you quit Feedline, the bridges lose their picture.

## Install

1. Download the zip from [Releases](https://github.com/Kortesaas/feedline/releases/latest), open it and move Feedline to Applications.
2. Open Feedline. macOS says it can't check the app, because it isn't registered with Apple. Click Done.
3. Open System Settings > Privacy & Security, scroll down and click Open Anyway. You only do this once.

macOS then asks if Feedline may use the local network. Without that it can't find any bridges.

## Getting started

1. Open **Sources** at the bottom of the window.
2. To use displays, windows or the Extra Display, click **Allow Screen Recording…**, switch Feedline on in the macOS settings, then quit Feedline and open it again. For cameras, click **Allow Cameras…**. Everything else works without this.
3. Double-click a source in the library on the left. It gets the next free key, up to 16 sources. Double-click it on the right to rename it, or drag it to another key. Two sources swap places. You can also drag something from the library onto a key: a used key then shows the new source, on every bridge that has it. Sources you already use are grey. To put one on several keys, allow it in the settings.
4. Go back to **Switcher** and select your bridge on the right.
5. Press the key of your source, then **ON AIR**.

![The Sources page with the library on the left and the keys on the right](docs/sources.png)

Bridges in the same network or VLAN show up by themselves. For any other bridge, click Add… and enter its address. If your Mac is in several networks, choose the one with the bridges in the settings under **Network**. The gear at the bottom left opens them.

## Sources

| Source | Good to know |
|---|---|
| Displays and windows | Any screen or open window |
| Extra Display | A second screen that isn't really there. Once you add it, macOS treats it like a connected display called "Feedline". Put a PowerPoint slide show or any window on it, and your own screen stays private. |
| Syphon | Resolume Arena, HeavyM, MadMapper, and OBS with a Syphon plug-in |
| Cameras | Webcams, capture cards and OBS Virtual Camera |
| NDI | Needs a program on the Mac that comes with NDI, such as [NDI Tools](https://ndi.video/tools/), Resolume or HeavyM. With sound, see below |
| Pictures | Your own images, for example a logo or a test pattern. Feedline keeps a copy, so you can move the original. |
| Texts and countdowns | A text, a clock, a countdown to a time of day or a timer you start yourself |
| Test patterns | Bars with a clock, grid, focus, checkerboard, ramps, grey steps and plain colours |
| Sync | A flash and a beep once a second, to compare picture and sound |
| Multiview | Several sources in one picture, see below |

### Sound

NDI sources send their sound along with the picture. On the **Sources** page, click the loudspeaker below a source to mute it, and click again to turn it back on. That counts for every bridge showing the source.

The meter on the picture is also the fader. Drag it up or down to change the volume, and double-click it to go back to normal. The meter turns grey while the source is muted.

The sound arrives about 70 ms after the picture, because it has to be encoded first. A multiview has no sound.

To listen on this Mac, open the settings, click **Sound** and choose a device under **Listen on**. The Switcher then has a **Monitoring** panel with its own volume. You hear what the selected bridge gets. To hear a single source instead, click the headphones below it, which also works while it's muted. Listening never changes what goes to the bridges.

## Switching

![The keys for sources, transition, fade to black and live stream](docs/keys.png)

Red means on air, green means selected but not on air. CUT changes the source at once. MIX fades to it, and Rate is how many seconds that takes. FTB fades the picture to black and back.

| Key | |
|---|---|
| 1–9 | Source |
| B | Fade to black |
| ⌘R | On air |

## Several bridges

The **Bridges** page shows all bridges below each other, each with its own keys, fade to black and ON AIR. The row at the bottom switches all of them together.

## Remote control

![The remote control in a browser, with the same keys as the app](docs/remote.png)

Open the settings, switch it on under **Remote** and scan the code with a phone, or open the address in any browser on your network. After entering the PIN you see the same pictures, keys and lamps as in the app, and phones get a smaller layout. Several people can use it at once.

- Under **Network**, video and remote control have separate settings. Your Mac can send video through one adapter or VLAN and be controlled through another.
- It needs very little bandwidth, well under 1 Mb/s, because the pictures are small and come once a second.
- Taking a bridge off air needs a second tap.
- Sources and multiviews are still set up in the app.
- The connection isn't encrypted, so use it only in networks you trust. **New PIN** signs everyone out.

![Phones, browsers and a Stream Deck reach the Mac through the control network, and the bridges get their video through a second network](docs/networks.svg)

### Companion and Stream Deck

In [Companion](https://bitfocus.io/companion), add the **Generic HTTP Requests** connection with `http://<address>:8321` as the base URL. Give each button a POST request with the header `{"Authorization": "Bearer <PIN>"}`:

| Request | |
|---|---|
| `/api/bridges/1/source/3` | Source 3 on bridge 1 |
| `/api/bridges/all/source/2` | Source 2 on every bridge |
| `/api/bridges/1/onair/on` | `on`, `off` or `toggle` |
| `/api/bridges/1/black/toggle` | Fade to black |
| `/api/bridges/2/multiview/1` | Multiview 1 on bridge 2, or `none` |
| `/api/transition/mix` | `cut` or `mix` |
| `/api/transition/rate/1.5` | Seconds |
| `/api/timers/4/start` | `start` or `reset` the timer on key 4 |

A GET request to `/api/state` returns everything as JSON. Bridges and sources are counted as in the app, starting at 1.

## Multiview

![The multiview editor with six sources, two of them on air](docs/multiview.png)

Open **Multiview** and choose a layout to start from. Drag sources into the boxes, then move and resize the boxes as you like. They snap to each other; hold ⌘ to place them freely and ⇧ to change their shape. Each picture can be flipped left to right or upside down. A box can also show what is on a bridge.

After saving there are two ways to use a multiview, and you can use both at once:

- **On a bridge all the time:** click **Show on Bridge**, or choose it under **Multiview** on the right side of the Switcher. It doesn't need a key. The source keys leave this bridge alone until you set Multiview to Off.
- **On a key:** click **Add to Sources**. You then switch to it like any other source.

If you change a multiview while it's on air, the bridge shows the change once you save.

What's on air gets a red frame. Under **Tally** you choose which bridge that refers to. With All Bridges, a source is red as soon as any bridge on air shows it. A bridge that shows a multiview all the time doesn't count as showing a source.

![Bridge 1 shows visuals, bridge 2 slides and bridge 3 the multiview. With All Bridges, visuals and slides are red. With Bridge 1, only visuals are red.](docs/tally.svg)

## Shows

**File > Save Show As…** puts the whole setup into one file: sources, pictures, texts, multiviews and what each bridge shows. Open it on this or another Mac to continue there. Network, remote and monitoring settings stay with the Mac.

## If something fails

- Under **Fallback** you choose a source for each bridge that's shown while its own source has no picture, for example a logo. As soon as the picture is there again, the bridge goes back to it. Feedline also shows a warning.

  ![When Resolume quits, the bridge shows the logo until Resolume is back](docs/fallback.svg)

- If a bridge loses power or its network cable, Feedline goes back on air as soon as the bridge is there again.
- If Feedline is closed by a crash, open it again and it goes back on air with the same sources.
- A program that is opened again, such as Resolume, comes back by itself.
- Closing the window doesn't stop the stream. While on air, the Mac stays awake.

## Limits

- 1080p at 25, 30, 50, 59.94 or 60 frames per second.
- Sound comes only from NDI sources and the Sync pattern, not yet from programs, windows, displays or cameras.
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

Pictures are mixed on the GPU, encoded with x264 and sent over SRT with a very small buffer. The bridge only accepts a stream that has an audio track, so Feedline adds a silent one when the source has no sound. The bridge's decoder is picky: of the encoder settings tried, Main profile with CABAC, one slice per frame and one reference frame came out clean. CAVLC, High profile and Apple's hardware encoder did not. The details are in [`VideoEncoder.swift`](Sources/FeedlineCore/VideoEncoder.swift).

`feedline-probe` sends test pictures from the command line and prints what the bridge reports:

```sh
swift run -c release feedline-probe <bridge address>
```

## License

[GPL 3.0](LICENSE). Other software used is listed in [THIRD-PARTY.md](THIRD-PARTY.md). The pictures on this page show made-up demo sources.

Feedline is not made by or connected with Blackmagic Design. ATEM is a trademark of Blackmagic Design.
