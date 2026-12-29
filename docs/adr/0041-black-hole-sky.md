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

## Consequences

- **GPU cost:** on a Retina built-in display a frame takes about 5.7 ms with the black hole and 1.7 ms with the solar system. The black hole therefore runs at 20 frames a second, the solar system and the fade between them at 30. The gas reads its noise from a table; hashing it per pixel took 11.8 ms.
- With Reduce Motion the scenes switch at once and stand still.
- In attention training the stars behind bend only during a run, when the hole is in the middle of the window.
