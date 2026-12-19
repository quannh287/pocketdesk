# Ghim cửa sổ và Âm thanh trên Mac

Lý do thiết kế của hai phần port từ SoundBar ([ADR 0022](adr/0022-soundbar-merged.md)); nội dung gốc bằng tiếng Anh. Phần nói về timer, Pomodoro và thống kê riêng của SoundBar nay do lõi Rust đảm nhiệm.

## Focus

- **Pinned, not frontmost.** Every other app of this kind follows whichever window is
  active, which cannot tell reading a spec from reading Twitter. Pinning is what makes
  the timer and the warning mean anything.
- **No permissions by default.** Window geometry comes from `CGWindowList`, which is not
  gated by TCC. The Accessibility API would be, and macOS binds that grant to a code
  signature that changes on every ad-hoc build — which is why only the opt-in full
  screen uses it.
- **The shove.** The dim jolts vertically, because peripheral vision reads vertical
  motion better, and snaps dark in two frames, because a step in contrast is what the
  periphery picks up at all. Only the display you drifted to jolts; the one holding the
  pinned window flashes its outline, so the warning says where to go back to. It repeats
  every 15 seconds while you stay away, and it is all Core Animation, so it costs no CPU.
- **Screenshots and screen shares are dimmed too**, because the overlay takes part in
  screen capture. It has to: a DisplayLink monitor, which is what a dual-HDMI USB-C hub
  drives on Apple silicon, is painted from a capture of a virtual display, so a window
  that opts out of capture never appears on that screen at all.
- **Switching Desktop does not black the display out.** `CGWindowList` reports no bounds
  for a window on an inactive Space, which is indistinguishable from a closed one, so each
  pinned window holds its last known hole for two seconds — per window, not for the set,
  or one window hopping Desktop would dim the display still holding the other.
- **Full-screen windows** live on their own Space, which the overlay deliberately does
  not join — joining it blacks the display out.

## Sounds

- **Shuffle** exists because Apple ships each sound as interchangeable variations, and
  looping one file has an audible seam.
- **Auto** deals the shape the built-in presets have — one broad bed under one sparser
  texture, because two sounds at equal weight fight each other. It never repeats the
  pairing it just played, and only uses sounds already on disk, so a rotation cannot
  start a download.
- **Own playback.** The app plays the audio itself rather than driving Apple's
  ComfortSounds engine, so it is independent of the System Settings toggle. The two do
  not stay in sync.
- **Sound follows the session.** `HostModel.syncSound` reads the same snapshot as the pin:
  a new session starts the chosen mix only when nothing is playing, a break fades the
  master to zero without touching the mix, and the end of the session stops it.
- **The tick is a sound of its own**, first in the sound list: on means it plays, with or
  without a session; inside a session it follows the clock (silent while paused, breaks by
  choice). Stop silences it with the mix.
- **The tick is a real clock** (`Ticker`): eight consecutive beats cut from public-domain/CC0
  recordings (`SoundKit/Resources/ticks-credits.txt`), played in turn so the tick/tock and
  its small irregularities survive. A synthesized click sounded fake. Its own small engine
  runs only while ticking, so a paused clock costs nothing.

## Cost

Measured with `top` and `footprint` on Apple silicon, three displays attached:

| | CPU | RAM |
|---|---|---|
| Idle, panel never opened | 0% | 14 MB |
| After the panel has been opened once | 0% | 43 MB |
| Focus session: three overlays, 10 Hz tracking, preset playing | ~3% | 44 MB |
| Playing two sounds, panel closed | ~1.2% | 50 MB |

RAM is `phys_footprint`, which is what Activity Monitor shows; `ps` reports roughly twice
that because it counts shared framework pages.

The panel is built on first open rather than at launch: `sizingOptions` makes SwiftUI lay
the whole thing out to report a content size, and that one pass costs 26 MB that a menu
bar app nobody opened does not need to pay.

A focus session counts down at 30 Hz but reads geometry at 10 Hz, because reading another
app's window geometry without Accessibility means asking `CGWindowList`, nothing pushes,
and every read copies the whole window list. That timer exists only while
a session runs, and it is registered in the common run loop modes — scheduled in the
default mode it would stall for as long as AppKit tracks events, which includes the whole
time this app's own popover is open.

The status item is the other half of that bill: assigning `button.title` on every tick
redrew `NSStatusBarButtonCell` thirty times a second for an unchanged string, which cost
more than the tracking it was reporting. It is assigned only when the text differs.

Reassigning the status item's image on a timer cost 2.5% of a core on its own — more than
decoding the audio — whether the frames were drawn live or prepared in advance. The bars
are `CALayer`s under a repeating `CABasicAnimation` instead, so the compositor runs them
and the app does nothing per frame.

## Housekeeping

- **Install is a source build.** Homebrew builds on your machine, so the ad-hoc
  signature is enough and Gatekeeper never sees a quarantined download.
- **The icon** is generated by `tools/makeicon.swift` — run it, pipe the PNG through
  `sips`/`iconutil`, and commit the resulting `AppIcon.icns`.
- **Downloaded sounds** land in `~/Library/Application Support/SoundBar/`.

## Prior art

Read for their source:

- [dim-the-lights](https://github.com/iamashwincherian/dim-the-lights) — that the whole
  thing is possible with no TCC permission at all, and that the tracking timer belongs in
  the common run loop modes. Both were load-bearing here.
- [vignette](https://github.com/hrdmax/vignette) — the clearest write-up of the dead ends:
  why no public API can slip a window between another app's windows, and why the overlay
  sits one level below the Dock.
- [FocusDim](https://github.com/NikRpk/FocusDim) and
  [focus-window-dimmer](https://github.com/turhe123/focus-window-dimmer) — the window and
  collection-behaviour settings that survive Spaces and full screen.
- [NotchFocus](https://github.com/code-vagabond/notchfocus) — shaking something
  click-through as the warning.

Studied for their behaviour, not their code:

- [HazeOver](https://hazeover.com/) — the original distraction dimmer, and the multi-display
  rules it settled on.
- [Window Focus](https://apps.apple.com/app/id1142625137) and
  [Focusdim](https://alternativeto.net/software/focusdim) — per-app intensity and
  highlight-by-border as alternatives to one global dim.
