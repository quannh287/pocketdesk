# PocketDesk for Kindle

A KOReader plugin that turns a jailbroken Kindle Paperwhite into a Focus second screen ([ADR 0017](../../docs/adr/0017-kindle-panel.md)).

1. **Jailbreak:** follow [kindlemodding.org](https://kindlemodding.org) (block OTA updates first, then install KUAL + KOReader).
2. **Install the plugin:** copy `pocketdesk.koplugin/` into `/mnt/us/koreader/plugins/`.
3. **Fonts:** copy `JetBrainsMono-Regular.ttf`, `-Medium.ttf`, `-Light.ttf` ([JetBrains Mono](https://github.com/JetBrains/JetBrainsMono/releases), static build) into `/mnt/us/koreader/fonts/`; without them KOReader's default font is used.
4. **Pair:** plug the Kindle into the Mac over USB, then Devices → Add Kindle; the app writes `pocketdesk.json` to the Kindle's root (`/mnt/us/`). If no Kindle is found, the app asks where to save the file so you can copy it by hand.
5. **Shortcut (optional):** copy `kual/pocketdesk/` into the Kindle's `extensions/`; KUAL then has a **PocketDesk** entry that opens the panel directly.
6. **Use:** KUAL → PocketDesk, or KOReader → Tools menu → PocketDesk. Keep it plugged in when used as a panel.

The JetBrains Mono font and `"seconds": false` (hide seconds) are optional.

Test the logic: `luajit apps/kindle/test_logic.lua`.
