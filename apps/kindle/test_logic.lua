-- luajit apps/kindle/test_logic.lua
package.path = arg[0]:gsub("test_logic.lua$", "") .. "pocketdesk.koplugin/?.lua;" .. package.path
local L = require("logic")
local t = function(s) return s end
local MIN = 60000

local function eq(a, b, what)
    if a ~= b then error(string.format("%s: expected %s, got %s", what, tostring(b), tostring(a)), 2) end
end

-- Clock: countdown rounds up like Android, minutes mode drops seconds.
local run = { mode = "pomodoro", isRunning = true, isFocusing = true, endsAt = 1000 + 18 * MIN + 41500, phase = "focus", round = 2 }
eq(L.clock_text(run, 1000, true), "18:42", "running countdown")
eq(L.clock_text(run, 1000, false), "19", "minutes mode rounds up")
eq(L.clock_text({ mode = "pomodoro", remainingMs = 90000 }, 0, true), "01:30", "paused uses remainingMs")
eq(L.clock_text({ mode = "timer", isRunning = true, startedAt = 0 }, 42 * MIN + 18000, true), "42:18", "timer counts up")
eq(L.clock_text({ mode = "pomodoro", overtime = true, isRunning = true, startedAt = 0 }, 27 * MIN + 14000, true), "+02:14", "overtime")
eq(L.mode_label(run, t), "Pomodoro · vòng 2/4", "round label")
eq(L.mode_label({ mode = "pomodoro", phase = "shortBreak" }, t), "Nghỉ ngắn", "break label")

-- A JSON null (any non-number) must not be read as a time.
eq(L.remaining({ mode = "pomodoro", isRunning = true, endsAt = {}, remainingMs = 5 }, 0), 5, "null endsAt")

-- Sprint: current first, then priority; done states and session `done` both count.
local s = {
    currentId = 5, done = { 6 }, isFocusing = true,
    tasks = {
        { id = 4, title = "a", priority = 1, state = "New", iteration = "P\\Sprint 24", estimate = 3, completedWork = 1 },
        { id = 5, title = "b", priority = 3, state = "Active", iteration = "P\\Sprint 24", estimate = 2 },
        { id = 6, title = "c", priority = 2, state = "New", iteration = "P\\Sprint 24", estimate = 1 },
        { id = 7, title = "d", priority = 1, state = "Done", iteration = "P\\Sprint 24" },
        { id = 9, title = "e", priority = 1, state = "New", iteration = "P\\Sprint 23" },
    },
}
local sp = L.sprint(s)
eq(sp.name, "Sprint 24", "sprint name")
eq(L.sprint({ sprintName = "Sprint 9", tasks = { { id = 1, title = "a" } } }).name, "Sprint 9", "typed sprint name when no iteration")
eq(sp.total, 4, "sprint total")
eq(sp.done, 2, "sprint done")
eq(sp.open[1].id, 5, "current first")
eq(sp.open[2].id, 4, "then priority")
eq(L.hours(sp.hours), "4 h", "hours left")
eq(L.hours(2.5), "2,5 h", "decimal comma")

-- Timeline: clipped to 08–18 local.
local tz = 7 * 3600000
local day0 = 20 * 86400000 - tz
local tl = L.timeline({ { day0 + 7 * 3600000, day0 + 9 * 3600000 }, { day0 + 13 * 3600000, day0 + 13 * 3600000 + 30 * MIN } }, tz)
eq(#tl, 2, "two blocks")
eq(tl[1][1], 0, "clipped at 08:00")
eq(tl[1][2], 0.1, "ends 09:00")
eq(L.duration(102 * MIN), "1h42", "duration")

-- Buttons follow the state.
eq(L.actions({ isFocusing = false }, t)[1][2], "startFocus", "idle starts")
eq(L.actions(s, t)[1][1], "Tiếp tục", "paused resumes")
eq(L.actions({ isFocusing = true, isRunning = true, overtime = true }, t)[1][1], "Nghỉ", "overtime break")

print("logic ok")
