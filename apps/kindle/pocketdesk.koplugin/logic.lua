-- Pure view logic for the panel: no KOReader modules, so `luajit apps/kindle/test_logic.lua` runs it.
-- Mirrors FocusState/clock() in apps/android/app/src/main/kotlin/dev/pocketdesk/Model.kt.

local M = {}

M.FOCUS_MS = 25 * 60 * 1000
local DONE = { Done = true, Closed = true, Removed = true }

-- JSON nulls decode to sentinels, not nil; only real numbers count.
local function num(v)
    if type(v) == "number" then return v end
end

local function is_pomodoro(s) return s.mode ~= "timer" end

function M.remaining(s, now)
    local ends = num(s.endsAt)
    if s.isRunning and is_pomodoro(s) and ends then return math.max(0, ends - now) end
    return num(s.remainingMs) or 0
end

function M.elapsed(s, now)
    local started = num(s.startedAt)
    if s.isRunning and started then return math.max(0, now - started) end
    return num(s.elapsedMs) or 0
end

-- `with_seconds = false` gives whole minutes, for a clock redrawn once a minute.
function M.clock(ms, counting_down, with_seconds)
    local s = counting_down and math.ceil(ms / 1000) or math.floor(ms / 1000)
    if not with_seconds then
        local m = counting_down and math.ceil(s / 60) or math.floor(s / 60)
        return string.format("%02d", m)
    end
    return string.format("%02d:%02d", math.floor(s / 60), s % 60)
end

function M.clock_text(s, now, with_seconds)
    if s.overtime then
        return "+" .. M.clock(math.max(0, M.elapsed(s, now) - M.FOCUS_MS), false, with_seconds)
    end
    if is_pomodoro(s) then return M.clock(M.remaining(s, now), true, with_seconds) end
    return M.clock(M.elapsed(s, now), false, with_seconds)
end

-- `t` is the gettext function, so labels stay translatable.
function M.mode_label(s, t)
    if not is_pomodoro(s) then return t("Timer · đếm lên") end
    if s.overtime then return t("Pomodoro · quá giờ") end
    if s.phase == "shortBreak" then return t("Nghỉ ngắn") end
    if s.phase == "longBreak" then return t("Nghỉ dài") end
    return string.format(t("Pomodoro · vòng %d/4"), num(s.round) or 1)
end

function M.is_done(s, task)
    if DONE[task.state] then return true end
    for _, id in ipairs(s.done or {}) do
        if id == task.id then return true end
    end
    return false
end

function M.current(s)
    local id = num(s.currentId)
    for _, task in ipairs(s.tasks or {}) do
        if task.id == id then return task end
    end
end

-- The sprint is the current task's iteration, else the most common one.
function M.iteration(s)
    local cur = M.current(s)
    if cur and cur.iteration and cur.iteration ~= "" then return cur.iteration end
    local count, best, best_n = {}, "", 0
    for _, task in ipairs(s.tasks or {}) do
        local it = task.iteration or ""
        if it ~= "" then
            count[it] = (count[it] or 0) + 1
            if count[it] > best_n then best, best_n = it, count[it] end
        end
    end
    return best
end

-- Short name for "Project\\Sprint 24": the last path segment.
function M.sprint_name(iteration)
    return iteration:match("([^\\/]+)$") or iteration
end

-- Open tasks of the sprint: the current one first, then by priority and id.
function M.sprint(s)
    local it = M.iteration(s)
    local open, done, total, hours = {}, 0, 0, 0
    local cur = num(s.currentId)
    for _, task in ipairs(s.tasks or {}) do
        if it == "" or (task.iteration or "") == it then
            total = total + 1
            if M.is_done(s, task) then
                done = done + 1
            else
                local left = math.max(0, (num(task.estimate) or 0) - (num(task.completedWork) or 0))
                hours = hours + left
                open[#open + 1] = { id = task.id, title = task.title or "", priority = num(task.priority) or 2,
                    hours = left, current = task.id == cur }
            end
        end
    end
    table.sort(open, function(a, b)
        if a.current ~= b.current then return a.current end
        if a.priority ~= b.priority then return a.priority < b.priority end
        return a.id < b.id
    end)
    local name = M.sprint_name(it)
    if name == "" then name = s.sprintName or "" end
    return { name = name, done = done, total = total, hours = hours, open = open }
end

function M.hours(h)
    local s = string.format("%.1f", h):gsub("%.0$", ""):gsub("%.", ",")
    return s .. " h"
end

function M.duration(ms)
    local m = math.floor(ms / 60000)
    if m < 60 then return string.format("%d'", m) end
    return string.format("%dh%02d", math.floor(m / 60), m % 60)
end

-- Today's runs as fractions of the 08:00–18:00 window, in local time (`tz_ms` = UTC offset).
function M.timeline(runs, tz_ms, from_h, to_h)
    from_h, to_h = from_h or 8, to_h or 18
    local day = 86400000
    local span = (to_h - from_h) * 3600000
    local out = {}
    for _, r in ipairs(runs or {}) do
        local a = (r[1] + tz_ms) % day - from_h * 3600000
        local b = a + (r[2] - r[1])
        a, b = math.max(0, a), math.min(span, b)
        if b > a then out[#out + 1] = { a / span, b / span } end
    end
    return out
end

-- Local offset from UTC in ms, from the device clock.
function M.tz_ms(now_s)
    now_s = now_s or os.time()
    return os.difftime(now_s, os.time(os.date("!*t", now_s))) * 1000
end

-- The buttons under the clock, as {label, action, args}; startFocus carries `mode`, sent first as selectMode.
function M.actions(s, t)
    if not s.isFocusing then
        return {
            { t("Bắt đầu Pomodoro"), "startFocus", { mode = "pomodoro" } },
            { t("Bắt đầu Timer"), "startFocus", { mode = "timer" } },
        }
    end
    local out = {}
    if s.overtime then
        out[#out + 1] = { t("Nghỉ"), "pause" }
    elseif s.isRunning then
        out[#out + 1] = { t("Tạm dừng"), "pause" }
    else
        out[#out + 1] = { t("Tiếp tục"), "resume" }
    end
    local cur = M.current(s)
    if cur then out[#out + 1] = { t("Xong"), "taskDone", { taskId = cur.id } } end
    out[#out + 1] = { t("Kết thúc"), "stopFocus", nil, "end" }
    return out
end

return M
