-- HTTPS client for the host's panel surface (docs/adr/0017-kindle-panel.md).
local DataStorage = require("datastorage")
local json = require("json")
local ltn12 = require("ltn12")
local socketutil = require("socketutil")
local https = require("ssl.https")
local logger = require("logger")

local SETUP = "/mnt/us/pocketdesk.json"
local Client = {}
Client.__index = Client

-- Returns nil, err when the setup file is missing or unreadable.
function Client.new()
    local f = io.open(SETUP, "r")
    if not f then return nil, "no setup file" end
    local ok, cfg = pcall(json.decode, f:read("*a"))
    f:close()
    if not ok or type(cfg) ~= "table" or not (cfg.url and cfg.cert and cfg.token) then
        return nil, "bad setup file"
    end
    local pem = DataStorage:getSettingsDir() .. "/pocketdesk.pem"
    local out = io.open(pem, "w")
    if not out then return nil, "cannot write cert" end
    out:write(cfg.cert)
    out:close()
    return setmetatable({ url = cfg.url, token = cfg.token, name = cfg.name, pem = pem, tz_ms = tonumber(cfg.tzMs), seconds = cfg.seconds ~= false }, Client)
end

function Client:request(method, path, body, block)
    local chunks, t0 = {}, os.time()
    -- KOReader is single-threaded: a short timeout keeps the UI alive when the Mac is gone.
    socketutil:set_timeout(block or 3, (block or 3) * 2)
    local payload = body and json.encode(body)
    local headers = { Authorization = "Bearer " .. self.token }
    if payload then
        headers["Content-Type"] = "application/json"
        headers["Content-Length"] = #payload
    end
    local ok, code = https.request({
        url = self.url .. path, method = method, headers = headers,
        source = payload and ltn12.source.string(payload) or nil,
        sink = socketutil.table_sink(chunks),
        cafile = self.pem, verify = "peer", protocol = "any",
    })
    socketutil:reset_timeout()
    logger.info("pocketdesk", method, path, body and body.action, os.time() - t0, "s", code)
    if not ok or code ~= 200 then return nil, code end
    local decoded, res = pcall(json.decode, table.concat(chunks))
    if not decoded then return nil, "bad json" end
    return res
end

-- No `after`: the host answers at once instead of long-polling, which would freeze KOReader's UI.
function Client:poll(tz_ms)
    return self:request("GET", string.format("/v1/focus?tzMs=%d", tz_ms))
end

-- `id` is chosen by the caller so a retry after a lost reply is deduplicated by the host.
-- The reply carries the new snapshot, so one TLS handshake covers the command and the refresh.
function Client:send(id, action, args, tz_ms, pre)
    return self:request("POST", string.format("/v1/cmd?tzMs=%d", tz_ms), { id = id, module = "focus", action = action, args = args or {}, pre = pre }, 8)
end

return Client
