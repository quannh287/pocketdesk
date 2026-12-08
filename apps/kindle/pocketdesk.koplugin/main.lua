local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Device = require("device")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local InputContainer = require("ui/widget/container/inputcontainer")
local UIManager = require("ui/uimanager")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local _ = require("gettext")

local Client = require("client")
local logic = require("logic")

local POLL_S = 15
local Screen = Device.screen

local Panel = InputContainer:extend{ modal = true, covers_fullscreen = true }

function Panel:init()
    self.dimen = Geom:new{ w = Screen:getWidth(), h = Screen:getHeight() }
    self.key_events = { Close = { { "Back" } } }
    self.client = Client.new()
    self.state, self.today, self.offset, self.lost_at = nil, nil, 0, nil
    self:build()
end

function Panel:now_ms()
    return os.time() * 1000 + self.offset
end

function Panel:text(str, size, bold)
    return TextBoxWidget:new{ text = str, face = Font:getFace("cfont", size), bold = bold,
        width = self.dimen.w - Screen:scaleBySize(48), alignment = "center" }
end

function Panel:build()
    local s = self.state
    local g = VerticalGroup:new{ align = "center" }
    local pad = function(h) g[#g + 1] = VerticalSpan:new{ width = Screen:scaleBySize(h) } end
    if not self.client then
        g[#g + 1] = self:text(_("Chưa có /mnt/us/pocketdesk.json. Bấm “Thêm Kindle” trên Mac rồi chép file sang."), 22)
    elseif not s then
        g[#g + 1] = self:text(_("Đang kết nối…"), 22)
    else
        local now = self:now_ms()
        g[#g + 1] = self:text(logic.clock_text(s, now, false), 120, true)
        g[#g + 1] = self:text(logic.mode_label(s, _), 22)
        local cur = logic.current(s)
        g[#g + 1] = self:text(cur and cur.title or _("Chưa chọn task"), 26, true)
        pad(12)
        local row = {}
        for i, a in ipairs(logic.actions(s, _)) do
            row[i] = { text = a[1], enabled = not self.lost_at, callback = function() self:command(a) end }
        end
        g[#g + 1] = ButtonTable:new{ buttons = { row }, width = self.dimen.w - Screen:scaleBySize(48), shrink_unneeded_width = true }
        pad(16)
        if self.today then
            g[#g + 1] = self:text(string.format(_("Hôm nay: %s · %d vòng"),
                logic.duration(self.today.focusMs or 0), self.today.rounds or 0), 22)
        end
        local sp = logic.sprint(s)
        g[#g + 1] = self:text(string.format(_("%s: %d/%d xong · còn %s"),
            sp.name, sp.done, sp.total, logic.hours(sp.hours)), 22, true)
        for i = 1, math.min(#sp.open, 6) do
            local t = sp.open[i]
            g[#g + 1] = self:text(string.format("%s%s · %s", t.current and "> " or "", t.title, logic.hours(t.hours)), 20)
        end
    end
    if self.lost_at then
        g[#g + 1] = self:text(string.format(_("mất kết nối từ %s"), os.date("%H:%M", self.lost_at)), 20)
    end
    g[#g + 1] = ButtonTable:new{ buttons = { { { text = _("Đóng"), callback = function() UIManager:close(self) end } } },
        width = self.dimen.w - Screen:scaleBySize(48) }
    self[1] = FrameContainer:new{ background = Blitbuffer.COLOR_WHITE, bordersize = 0, padding = 0,
        CenterContainer:new{ dimen = self.dimen, g } }
end

function Panel:onClose()
    UIManager:close(self)
    return true
end

function Panel:redraw(mode)
    self:build()
    UIManager:setDirty(self, mode or "ui")
end

-- The clock moves on the device's own time; the host is only asked for changes.
function Panel:tick()
    local s = self.state
    if s then self:redraw("fast") end
    UIManager:scheduleIn(60 - os.time() % 60, self.tick_fn)
end

function Panel:poll()
    if not self.client then return end
    local res = self.client:poll(logic.tz_ms())
    if res and res.state then
        local phase_changed = self.state and (self.state.phase ~= res.state.phase or self.state.isFocusing ~= res.state.isFocusing)
        self.state, self.today, self.lost_at = res.state, res.today, nil
        self.offset = res.hostNow - os.time() * 1000
        self:redraw(phase_changed and "full" or "ui")
    elseif not self.lost_at then
        self.lost_at = os.time()
        self:redraw()
    end
    UIManager:scheduleIn(POLL_S, self.poll_fn)
end

-- A tap sends once with a fresh id; the host dedups a retry of the same id, so no optimistic update.
function Panel:command(a)
    local action, args = a[2], a[3] or {}
    local id = string.format("%d-%d", os.time(), math.random(1e9))
    if action == "startFocus" and args.mode then
        self.client:send(id .. "m", "selectMode", { mode = args.mode })
        args = {}
    end
    self.client:send(id, action, args)
    UIManager:unschedule(self.poll_fn)
    self:poll()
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

function PocketDesk:init()
    self.ui.menu:registerToMainMenu(self)
end

function PocketDesk:addToMainMenu(menu_items)
    menu_items.pocketdesk = {
        text = _("PocketDesk"),
        sorting_hint = "tools",
        callback = function() UIManager:show(Panel:new{}) end,
    }
end

return PocketDesk
