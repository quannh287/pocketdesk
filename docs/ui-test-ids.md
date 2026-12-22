# UI test ids

Stable ids so agents and UI tests can drive the phone app without reading pixels. Same ids on Android (`testTag`, exposed as `resource-id`) and iOS (`accessibilityIdentifier`). Labels are the visible text; state is `accessibilityValue` on iOS.

## Rules

- **Add an id to every control and every state a test must read.** A new screen is not done without them.
- **Ids are lowercase dot paths** (`screen.area.item`); `<id>` is the task id from the host.
- **State goes in the label or value**, never in the id (`tasks.row.7` is "selected" or "not selected").

## Ids

- **Screens (Android):** `screen.pair`, `screen.tasks`, `screen.focus`, `screen.settings`.
- **Tasks:** `tasks.summary`, `tasks.host` (Mac chip), `tasks.settings`, `tasks.add.field`, `tasks.add.submit`, `tasks.mode.pomodoro`, `tasks.mode.timer`, `tasks.start`, `tasks.empty`.
- **Task list:** `tasks.row.<id>`, `tasks.group.<id>`, `tasks.group.<id>.toggle`, `tasks.done.toggle`, `tasks.done.<id>`.
- **Projects on Today:** `project.<id>` (opens its tasks; open/closed, `0` holds the tasks in no project), `project.<id>.focus`.
- **Task menu and dialogs:** `tasks.menu.edit`, `tasks.menu.addChild`, `tasks.menu.complete`, `tasks.menu.delete`, `dialog.field`, `dialog.confirm`, `dialog.cancel`.
- **Focus:** `focus.clock` (label is `mm:ss`, state running/paused), `focus.mode`, `focus.pause`, `focus.done`, `focus.end`, `focus.wholeProject` (only while one task of a project session has the clock), `focus.tasks`, `focus.task.<id>` (current/done/queued).
- **Sound (Mac source, host has a player):** `focus.sound` (label is the preset, state playing/off), `sound.preset` (label is the preset name), `sound.master`, `sound.tick`, `sound.hush` (on/off), `sound.shuffle`, `sound.stop`.
- **Link:** `link.banner` (waiting or lost; absent when connected).
- **Settings:** `settings.close`, `settings.back`, `settings.host`, `settings.pair`, `settings.icon.<clay|flat|pocket|dial|desk>`, `pair.invite`, `pair.paste`, `pair.submit`, `host.forget`, `host.forget.confirm`, `host.forget.cancel`.

## Driving it

- **Android:** `scripts/android-ui.sh dump | tap <id> | type <id> <text>` (uiautomator; set `ANDROID_SERIAL` with several devices).
- **iOS:** XCUITest or any accessibility driver, matching `accessibilityIdentifier`.
- **Known gap:** uiautomator does not expose Compose state descriptions, so read state from the label or from the host audit log.
