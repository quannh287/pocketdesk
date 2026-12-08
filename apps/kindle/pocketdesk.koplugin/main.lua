local Blitbuffer = require("ffi/blitbuffer")
local Device = require("device")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

local Client = require("client")
local logger = require("logger")
local logic = require("logic")
local okF, ffiutil = pcall(require, "ffi/util")

local POLL_S = 15
local POLL_RUNNING_S = 30 -- each poll blocks the single UI thread, freezing the per-second clock
local Screen = Device.screen
local BLACK, FG2, FG3, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_GRAY_6, Blitbuffer.COLOR_GRAY_B, Blitbuffer.COLOR_WHITE
local PILL = Blitbuffer.COLOR_GRAY_D
local okU, Utf8Proc = pcall(require, "ffi/utf8proc")
local function upper(str) return okU and Utf8Proc.uppercase_dumb(str) or str:upper() end
local DESIGN_W = 1072 -- apps/kindle/mock/panel.html portrait; every size below is in those px
local PAD_TOP = 40 -- the glass edge hides the first rows on the PW3, so the status text sits lower than in the mock
local WEEKDAY = { "Chủ Nhật", "Thứ Hai", "Thứ Ba", "Thứ Tư", "Thứ Năm", "Thứ Sáu", "Thứ Bảy" }

local Panel = InputContainer:extend{ modal = true, covers_fullscreen = true }

function Panel:init()
    self.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }
    self.k = self.dimen.w / DESIGN_W
    self.key_events = { Close = { { "Back" } } }
    self.ges_events = { Tap = { GestureRange:new{ ges = "tap", range = self.dimen } } }
    self.client = Client.new()
    self.state, self.today, self.offset, self.lost_at = nil, nil, 0, nil
    self.hits = {}
end

function Panel:S(n) return math.floor(n * self.k + 0.5) end

function Panel:now_ms() return os.time() * 1000 + self.offset end

-- The Mac's UTC offset from pocketdesk.json; the Kindle's own clock zone is usually UTC.
function Panel:tz() return (self.client and self.client.tz_ms) or logic.tz_ms() end

-- `ms` is host time; returns os.date fields in the Mac's timezone.
function Panel:local_date(fmt, ms) return os.date("!" .. fmt, math.floor((ms + self:tz()) / 1000)) end

-- JetBrains Mono must sit in koreader/fonts; without it KOReader's default face is used.
function Panel:face(size, weight)
    local file = ({ light = "JetBrainsMono-Light.ttf", medium = "JetBrainsMono-Medium.ttf" })[weight] or "JetBrainsMono-Regular.ttf"
    -- Font:getFace scales its size by the screen DPI itself, so undo that to land on the design px.
    local pt = math.floor(self:S(size) * 100 / Screen:scaleBySize(100) + 0.5)
    return Font:getFace(file, pt) or Font:getFace("cfont", pt)
end

-- `align` is relative to x: "center" or "right" anchor on x, otherwise x is the left edge.
function Panel:text(bb, str, x, y, size, o)
    o = o or {}
    local tw = TextWidget:new{ text = str, face = self:face(size, o.weight), fgcolor = o.fg or BLACK,
        max_width = o.max and self:S(o.max) or nil, bold = o.bold }
    local w, h = tw:getSize().w, tw:getSize().h
    local px = x
    if o.align == "center" then px = x - w / 2 elseif o.align == "right" then px = x - w end
    tw:paintTo(bb, math.floor(px + 0.5), math.floor(y + 0.5))
    tw:free()
    return w, h
end

function Panel:measure(str, size, weight)
    local tw = TextWidget:new{ text = str, face = self:face(size, weight) }
    local w = tw:getSize().w
    tw:free()
    return w
end

local function fl(n) return math.floor(n + 0.5) end

function Panel:rule(bb, y) bb:paintRect(0, y, self.dimen.w, self:S(2), FG3) end

-- Seconds are on unless pocketdesk.json sets "seconds": false; they cost a partial refresh per second while running.
function Panel:secs() return not self.client or self.client.seconds ~= false end

function Panel:hit(x, y, w, h, fn) self.hits[#self.hits + 1] = { x = x, y = y, w = w, h = h, fn = fn } end

function Panel:status(bb)
    local S = function(n) return self:S(n) end
    local name = (self.client and self.client.name) or "Mac"
    self:text(bb, name, S(56), S(PAD_TOP), 32, { fg = FG2, max = 600 })
    local dot = S(16)
    local cx, cy = fl(self.dimen.w - S(56) - dot / 2), S(PAD_TOP + 21)
    if self.lost_at then
        bb:paintCircle(cx, cy, fl(dot / 2), BLACK, S(3))
        self:text(bb, string.format(_("mất kết nối từ %s"), self:local_date("%H:%M", self.lost_at * 1000 + self.offset)), cx - dot, S(PAD_TOP), 32, { fg = FG2, align = "right" })
    else
        bb:paintCircle(cx, cy, fl(dot / 2), BLACK)
        self:text(bb, self:local_date("%H:%M", self:now_ms()), cx - dot, S(PAD_TOP), 32, { fg = FG2, align = "right" })
    end
end

function Panel:timer(bb, y)
    local S, s = function(n) return self:S(n) end, self.state
    local cx = self.dimen.w / 2
    local _w, h = self:text(bb, upper(logic.mode_label(s, _)), cx, y, 34, { fg = FG2, align = "center" })
    y = y + h + S(8)
    local run = s.isRunning
    -- CSS line-height 1 in the mock: the glyph box is taller than the font size, so pull it up and advance by the size.
    self:text(bb, logic.clock_text(s, self:now_ms(), self:secs()), cx, y - S(46), 260, { weight = "light", fg = run and BLACK or FG2, align = "center" })
    y = y + S(233) + S(8)

    local filled = (s.phase == "shortBreak" or s.phase == "longBreak") and (tonumber(s.round) or 1) or (tonumber(s.round) or 1) - 1
    if s.mode ~= "timer" and s.isFocusing then
        local r, gap = S(15), S(30)
        local x0 = cx - (4 * 2 * r + 3 * gap) / 2 + r
        for i = 1, 4 do
            local px = fl(x0 + (i - 1) * (2 * r + gap))
            if i <= filled then bb:paintCircle(px, y + r, r, BLACK)
            elseif i == filled + 1 then bb:paintCircle(px, y + r, r, BLACK, S(3)); bb:paintCircle(px, y + r, S(7), BLACK)
            else bb:paintCircle(px, y + r, r, FG2, S(3)) end
        end
    end
    y = y + S(30) + S(8)

    local cur = logic.current(s)
    if cur then
        local idw = self:measure("#" .. cur.id, 34, "medium")
        local room = S(900) - idw - S(18)
        local titlew = math.min(self:measure(cur.title or "", 34), room)
        local x0 = fl(cx - (idw + S(18) + titlew) / 2)
        self:text(bb, "#" .. cur.id, x0, y, 34, { weight = "medium", fg = FG2 })
        self:text(bb, cur.title or "", x0 + idw + S(18), y, 34, { fg = FG2, max = room / self.k })
    else
        self:text(bb, _("Chưa chọn task"), cx, y, 34, { fg = FG2, align = "center" })
    end
    y = y + S(44) + S(8)

    local acts = logic.actions(s, _)
    local widths, total = {}, 0
    for i, a in ipairs(acts) do
        local ghost = a[4] == "end"
        local w = self:measure(a[1], 34, "medium")
        widths[i] = w + S(ghost and 40 or 72)
        total = total + widths[i]
    end
    total = total + (#acts - 1) * S(18)
    local x, ph = fl(cx - total / 2), S(96)
    for i, a in ipairs(acts) do
        local ghost = a[4] == "end"
        local fg = self.lost_at and FG3 or (ghost and FG2 or BLACK)
        if not ghost then bb:paintRoundedRect(fl(x), y, fl(widths[i]), ph, PILL, fl(ph / 2)) end
        self:text(bb, a[1], x + widths[i] / 2, fl(y + (ph - S(45)) / 2), 34, { weight = "medium", fg = fg, align = "center" })
        if not self.lost_at then self:hit(fl(x), y, fl(widths[i]), ph, function() self:command(a) end) end
        x = x + widths[i] + S(18)
    end
    return y + ph
end

function Panel:header(bb, left, right, y)
    local S = function(n) return self:S(n) end
    self:text(bb, upper(left), S(56), y, 26, { fg = FG2, max = 520 })
    if right then self:text(bb, upper(right), self.dimen.w - S(56), y, 26, { fg = FG2, align = "right", max = 440 }) end
    return y + S(34) + S(12)
end

function Panel:widget_today(bb, y, sp)
    local S = function(n) return self:S(n) end
    local d = os.date("!*t", math.floor((self:now_ms() + self:tz()) / 1000))
    y = self:header(bb, _("Hôm nay"), string.format("%s %d/%d", WEEKDAY[d.wday], d.day, d.month), y + S(18))
    local t = self.today or {}
    local stats = { { tostring(t.rounds or 0), _("pomodoro") }, { logic.duration(t.focusMs or 0), _("focus") }, { tostring(sp.done), _("task xong") } }
    local x = S(56)
    for _i, st in ipairs(stats) do
        local w = self:text(bb, st[1], x, y, 58, {})
        local w2 = self:text(bb, st[2], x, y + S(76), 24, { fg = FG2 })
        x = x + math.max(w, w2) + S(48)
    end
    y = y + S(76) + S(32) + S(12)
    local bx, bw, bh = S(56), self.dimen.w - S(112), S(36)
    bb:paintBorder(bx, y, bw, bh, S(2), FG3)
    for _i, r in ipairs(logic.timeline(t.runs, self:tz())) do
        bb:paintRect(fl(bx + r[1] * bw), y + S(4), math.max(S(2), fl((r[2] - r[1]) * bw)), bh - S(8), BLACK)
    end
    local ms = (self:now_ms() + self:tz()) % 86400000
    local f = (ms - 8 * 3600000) / (10 * 3600000)
    if f >= 0 and f <= 1 then bb:paintRect(fl(bx + f * bw - S(2)), y - S(10), S(4), bh + S(20), BLACK) end
    y = y + bh + S(4)
    for i, h in ipairs({ "08", "10", "12", "14", "16", "18" }) do
        self:text(bb, h, bx + (i - 1) / 5 * bw, y, 22, { fg = FG2, align = i == 1 and nil or (i == 6 and "right" or "center") })
    end
    y = y + S(30) + S(18)
    self:rule(bb, y)
    return y + S(2)
end

-- Ticked meter like the mock: 14 px segments, 4 px gaps, filled up to `frac`.
function Panel:meter(bb, x, y, w, h, frac)
    local S = function(n) return self:S(n) end
    bb:paintBorder(x, y, w, h, S(2), FG2)
    local fillw, seg, gap = fl(w * frac), S(14), S(4)
    local px = x
    while px < x + fillw do
        bb:paintRect(px, y, math.min(seg, x + fillw - px), h, BLACK)
        px = px + seg + gap
    end
end

function Panel:widget_sprint(bb, y, sp)
    local S = function(n) return self:S(n) end
    local name = sp.name ~= "" and sp.name or _("Sprint")
    y = self:header(bb, name, nil, y + S(18))
    local w = self:text(bb, (logic.hours(sp.hours):gsub(" h$", "")), S(56), y, 58, {})
    self:text(bb, _("h còn lại"), S(56) + w + S(8), y + S(28), 28, { fg = FG2 })
    y = y + S(58) + S(12)
    local label, num = _("Task xong"), string.format("%d/%d", sp.done, sp.total)
    local lw, nw = self:measure(label, 26), self:measure(num, 30, "medium")
    self:text(bb, label, S(56), y, 26, { fg = FG2 })
    self:text(bb, num, self.dimen.w - S(56), y - S(2), 30, { weight = "medium", align = "right" })
    local mx = S(56) + lw + S(18)
    self:meter(bb, mx, y + S(6), self.dimen.w - S(56) - nw - S(18) - mx, S(22), sp.total > 0 and sp.done / sp.total or 0)
    y = y + S(34) + S(18)
    self:rule(bb, y)
    return y + S(2)
end

function Panel:widget_rest(bb, y, sp)
    local S = function(n) return self:S(n) end
    local open = sp.open
    y = self:header(bb, _("Task còn lại"), string.format(_("%d task · %s"), #open, logic.hours(sp.hours)), y + S(18))
    local row = S(48)
    local cap = math.max(1, math.floor((self.dimen.h - S(110) - y) / row) - 1)
    local right = self.dimen.w - S(56)
    local chosen = {}
    for _i, id in ipairs(self.state.selected or {}) do chosen[id] = true end
    for i = 1, math.min(cap, #open) do
        local t = open[i]
        local fg = t.current and BLACK or FG2
        if i > 1 then bb:paintRect(S(56), y, self.dimen.w - S(112), S(2), FG3) end
        local ty = y + S(8)
        -- Checkbox = toggleSelected (the task joins or leaves the focus set); the rest of the row = selectTask.
        local cb = S(34)
        bb:paintBorder(S(56), ty - S(2), cb, cb, S(3), fg)
        if chosen[t.id] then bb:paintRect(S(56) + S(9), ty - S(2) + S(9), cb - S(18), cb - S(18), BLACK) end
        if not self.lost_at then
            self:hit(0, y, S(190), row, function() self:command({ "", "toggleSelected", { taskId = t.id } }) end)
            self:hit(S(190), y, self.dimen.w - S(190), row, function() self:command({ "", "selectTask", { taskId = t.id } }) end)
        end
        self:text(bb, "#" .. t.id, S(112), ty, 26, { weight = "medium", fg = fg })
        self:text(bb, logic.hours(t.hours), right, ty, 26, { fg = fg, align = "right" })
        local bw, bh = self:measure("P" .. t.priority, 24) + S(16), S(34)
        local bx = right - S(110) - S(16) - bw
        if t.current then
            bb:paintRect(bx, ty - S(2), bw, bh, BLACK)
            self:text(bb, "P" .. t.priority, bx + bw / 2, ty, 24, { fg = WHITE, align = "center" })
        else
            bb:paintBorder(bx, ty - S(2), bw, bh, S(2), FG2)
            self:text(bb, "P" .. t.priority, bx + bw / 2, ty, 24, { fg = FG2, align = "center" })
        end
        self:text(bb, t.title, S(190), ty, 26, { fg = BLACK, max = (bx - S(190) - S(16)) / self.k, weight = t.current and "medium" or nil })
        y = y + row
    end
    if #open > cap then self:text(bb, string.format(_("+%d task nữa"), #open - cap), S(56), y + S(6), 24, { fg = FG2 }) end
end

function Panel:paint_body(bb)
    local S = function(n) return self:S(n) end
    if not self.client then
        self:text(bb, _("Chưa có /mnt/us/pocketdesk.json. Bấm “Thêm Kindle” trên Mac rồi chép file sang."), S(56), S(200), 30, { max = 960 })
        return
    end
    self:status(bb)
    if not self.state then
        self:text(bb, _("Đang kết nối…"), self.dimen.w / 2, S(300), 34, { fg = FG2, align = "center" })
        return
    end
    local y0 = self:timer(bb, S(PAD_TOP + 52)) + S(28)
    local sp = logic.sprint(self.state)
    local wy = self:widget_today(bb, y0, sp)
    wy = self:widget_sprint(bb, wy, sp)
    self:widget_rest(bb, wy, sp)
end

-- The PW3 has no Back key, so a tap target on the bottom edge is the only way out.
function Panel:close_button(bb)
    local S = function(n) return self:S(n) end
    local w, h = S(300), S(90)
    local x, y = fl((self.dimen.w - w) / 2), self.dimen.h - h - S(8)
    self:text(bb, _("Đóng"), self.dimen.w / 2, y + S(24), 28, { fg = FG2, align = "center" })
    self:hit(x, y, w, h, function() UIManager:close(self) end)
end

function Panel:paintTo(bb, x, y)
    self.dimen.x, self.dimen.y = x, y
    bb:paintRect(x, y, self.dimen.w, self.dimen.h, WHITE)
    self.hits = {}
    self:paint_body(bb)
    self:close_button(bb)
end

function Panel:onTap(_arg, ges)
    local p = ges.pos
    for _i, h in ipairs(self.hits) do
        if p.x >= h.x and p.x <= h.x + h.w and p.y >= h.y and p.y <= h.y + h.h then
            h.fn()
            return true
        end
    end
end

function Panel:onClose()
    UIManager:close(self)
    return true
end

function Panel:redraw(mode, region) UIManager:setDirty(self, mode or "ui", region) end

local FULL_S = 600 -- seconds between flashing refreshes; clears the ghosting partial updates leave

function Panel:ticking() return self:secs() and self.state and self.state.isRunning end

-- Seconds until just after the next wall-clock second, so every tick shows a new digit instead of drifting.
local function to_next_second()
    if not okF then return 1 end
    local _s, us = ffiutil.gettime()
    return 1.05 - us / 1e6
end

-- Only the status bar and clock change between polls, so only that strip is refreshed.
function Panel:tick()
    if self.state then
        local now = os.time()
        if self.last_tick and now - self.last_tick > 1 and self:ticking() then logger.info("pocketdesk tick gap", now - self.last_tick, "s") end
        self.last_tick = now
        self.last_full = self.last_full or now
        if now - self.last_full >= FULL_S then
            self.last_full = now
            self:redraw("full")
        elseif now % 60 == 0 or not self:ticking() then
            self:redraw("ui", Geom:new{ x = 0, y = 0, w = self.dimen.w, h = self:S(410) })
        else
            -- A2 is ~5x faster than "ui"; the minute redraw above restores full quality.
            self:redraw("fast", Geom:new{ x = 0, y = self:S(150), w = self.dimen.w, h = self:S(260) })
        end
    end
    UIManager:scheduleIn(self:ticking() and to_next_second() or (60 - os.time() % 60), self.tick_fn)
end

function Panel:apply(res)
    if res and res.state then
        local old, was_lost = self.state, self.lost_at
        local changed = not old or was_lost or res.rev ~= self.rev
        self.state, self.today, self.lost_at, self.rev = res.state, res.today, nil, res.rev
        self.offset = res.hostNow - os.time() * 1000
        if changed then
            self:redraw((old and (old.phase ~= res.state.phase or old.isFocusing ~= res.state.isFocusing)) and "full" or "ui")
        end
    elseif not res and not self.lost_at then
        self.lost_at = os.time()
        self:redraw()
    end
end

function Panel:poll()
    if not self.client then return end
    self:apply(self.client:poll(self:tz()))
    UIManager:scheduleIn(self:ticking() and POLL_RUNNING_S or POLL_S, self.poll_fn)
end

-- A tap sends once with a fresh id; the host dedups a retry of the same id, so no optimistic update.
function Panel:command(a)
    local action, args = a[2], a[3] or {}
    local id = string.format("%d-%d", os.time(), math.random(1e9))
    local pre
    if action == "startFocus" and args.mode then
        if not self.state or self.state.mode ~= args.mode then pre = { { action = "selectMode", args = { mode = args.mode } } } end
        args = {}
    end
    UIManager:unschedule(self.poll_fn)
    local res = self.client:send(id, action, args, self:tz(), pre)
    -- No snapshot in the reply (late reply, or a host without `pre`): resync now instead of waiting for the next poll.
    if not (res and res.state) then res = self.client:poll(self:tz()) end
    self:apply(res)
    UIManager:scheduleIn(self:ticking() and POLL_RUNNING_S or POLL_S, self.poll_fn)
end

function Panel:onShow()
    math.randomseed(os.time())
    self.tick_fn = function() self:tick() end
    self.poll_fn = function() self:poll() end
    -- ponytail: keeps the Kindle awake while open; an unplugged panel will drain the battery.
    os.execute("lipc-set-prop com.lab126.powerd preventScreenSaver 1")
    self:poll()
    self:tick()
end

function Panel:onCloseWidget()
    UIManager:unschedule(self.tick_fn)
    UIManager:unschedule(self.poll_fn)
    os.execute("lipc-set-prop com.lab126.powerd preventScreenSaver 0")
end

local PocketDesk = WidgetContainer:extend{ name = "pocketdesk", is_doc_only = false }

local LAUNCH_FLAG = "/mnt/us/.pocketdesk-launch" -- set by the KUAL entry

function PocketDesk:init()
    self.ui.menu:registerToMainMenu(self)
    if os.remove(LAUNCH_FLAG) then UIManager:nextTick(function() UIManager:show(Panel:new{}) end) end
end

function PocketDesk:addToMainMenu(menu_items)
    menu_items.pocketdesk = {
        text = _("PocketDesk"),
        sorting_hint = "tools",
        callback = function() UIManager:show(Panel:new{}) end,
    }
end

return PocketDesk
