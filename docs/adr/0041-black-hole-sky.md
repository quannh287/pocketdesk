# ADR 0041 — A black hole for focus: a second scene, and the wallpaper during a round

**Status:** Accepted; done on macOS. **Date:** 2026-12-29. Extends [ADR 0040](0040-attention-training.md).

## Context

- While focusing, everything else should look like it is being pulled in. The solar system does not say that.

## Decision

- **Attention training offers two scenes:** solar system (default) or black hole (shown as "Gargantua"), picked before the run and kept as `attentionScene`. "Vừa lơ đãng" works in both: here the gas ripples and dims, then settles.
- **The live wallpaper follows the session by default:** a black hole during a focus round, the solar system on a break and when no session runs. `wallpaperScene` can hold it on either one. One fades into the other over four seconds.
- **Shaped like Gargantua, drawn by us:** the film's look is documented in [James et al. 2015](https://arxiv.org/abs/1502.03808): even brightness on both sides, a round shadow, pale warm gas. The eye sits higher (12° against the film's 3°), so the near side shows as rust-coloured clouds that cover part of the lower arc. The paper's figures are CC BY-NC-ND and fan wallpapers have unknown licences, so nothing from them ships.
- **Only seven rocks fall in.** Hundreds of dust grains read as scratches and pulled the eyes off the hole. None crosses the dark middle.
- **Light paths are worked out once:** a hole that does not spin bends light the same way in every plane, so one 512×512 table of distance by ray offset and angle serves every size and screen. Each frame looks it up instead of tracing rays. The film's hole spins at 0.6, which would need a table per view for a barely different outline.
- **The gas is worked out once too:** its rings and billows are a 2048×2048 map of angle by distance. A frame only winds the map up and pulls it inward, in two layers of 26 seconds that take turns. Each round of a layer starts turned another way, so the repeat does not show.
- **A ship shows how far the round has come:** in the wallpaper a ring-shaped ship crosses over the hole from left to right during one focus round (25 minutes for a timer, which has no end). It stops while the session is paused. Outside a round, when the wallpaper is held on the black hole, it waits at the left end of the disk, smaller and with its ring at rest: a moving ship always means a round is running. It is our own design, not the film's model. Attention training has no ship: a familiar shape moving nearby would pull the eyes off the hole.

## Consequences

- **GPU cost:** drawn back to back at 3456×2234 on the same Mac, a frame of the hole takes 1.6 ms, down from 2.9 ms before the gas map, and the ship 0.3 ms. The black hole runs at 20 frames a second, 60 in the screen saver, where the ship flies about 8 times faster and 20 looks jerky; the solar system and the fade between them at 30.
- **Screen saver:** `Gargantua.saver` and `SolarSystem.saver` draw into IOSurfaces instead of Metal drawables. In the full-screen screen saver macOS holds drawables back, each wait blocks the main thread for up to a second, and the picture fell to 2–5 frames a second; with IOSurfaces it holds 60 on three displays.
- **Memory:** the gas map takes about 21 MB of GPU memory once a black hole has been shown.
- With Reduce Motion the scenes switch at once and stand still.
- In attention training the stars behind bend only during a run, when the hole is in the middle of the window.
