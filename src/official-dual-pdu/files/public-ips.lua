local fs = require "nixio.fs"
local ip = require "luci.ip"
local json = require "luci.jsonc"
local run = "/tmp/nradio-pdu/"
local window = 3600
local providers = {
    {"IPIP", "https://myip.ipip.net/s"},
    {"Cloudflare", "https://www.cloudflare.com/cdn-cgi/trace"},
    {"ipify", "https://api64.ipify.org/"},
    {"icanhazip", "https://ipv%s.icanhazip.com/"},
    {"ifconfig.me", "https://ifconfig.me/ip"},
    {"ident.me", "https://ident.me/"}
}
local M = {}

local function output(command)
    local stream = io.popen(command)
    if not stream then return "" end
    local value = stream:read("*a")
    stream:close()
    return value or ""
end

local function literal(value, family)
    if type(value) ~= "string" or not value:match("^[%x:.]+$") then return end
    local address = ip.new(value)
    if address and ((family == 4 and address:is4()) or (family == 6 and address:is6())) then
        return address:string()
    end
end

function M.source(device, family)
    if not device or not device:match("^[%w_.-]+$") then return "" end
    local listing = output("ip -" .. family .. " -o addr show dev " .. device .. " scope global 2>/dev/null")
    local fallback
    for line in listing:gmatch("[^\n]+") do
        local address = literal(line:match("%sinet6?%s+([^/ ]+)"), family)
        if address and not line:find("tentative", 1, true) and not line:find("dadfailed", 1, true) then
            if not line:find("deprecated", 1, true) then return address end
            fallback = fallback or address
        end
    end
    return fallback or ""
end

local function binding(slot, family, device, address)
    if not address or address == "" then return end
    local index = fs.readfile("/sys/class/net/" .. device .. "/ifindex")
    if not index then return end
    local session = fs.readfile(run .. "session-" .. slot .. "-" .. family) or ""
    return table.concat({device, index, address, session}, "|")
end

local function cache(slot, family)
    return run .. "public-" .. slot .. "-" .. family .. ".json"
end

local function read(path, key)
    if key then
        local raw = fs.readfile(path)
        local data = raw and json.parse(raw)
        if type(data) == "table" and data.binding == key and type(data.seen) == "table" then return data end
    end
    return {binding=key, seen={}, checked=0}
end

local function prune(data, now)
    for address, hits in pairs(data.seen) do
        for provider, stamp in pairs(hits) do
            if stamp <= now - window or stamp > now then hits[provider] = nil end
        end
        if not next(hits) then data.seen[address] = nil end
    end
end

function M.status(slot, family, device, address)
    local data = read(cache(slot, family), binding(slot, family, device, address))
    prune(data, os.time())
    local rows = {}
    for value, hits in pairs(data.seen) do
        local last, names = 0, {}
        for _, provider in ipairs(providers) do last = math.max(last, hits[provider[1]] or 0) end
        for _, provider in ipairs(providers) do
            if hits[provider[1]] == last then names[#names + 1] = provider[1] end
        end
        rows[#rows + 1] = {ip=value, sources=names, seen=last, current=last == data.checked}
    end
    table.sort(rows, function(a, b)
        if a.seen ~= b.seen then return a.seen > b.seen end
        return a.ip < b.ip
    end)
    return {rows=rows, checked=data.checked}
end

local function lookup(provider, family, device, source, modern)
    local interface = modern and ("ifhost!" .. device .. "!" .. source) or device
    local url = provider[2]:gsub("%%s", tostring(family))
    local response = output("curl -" .. family .. " --noproxy '*' --interface '" .. interface ..
        "' -fsS --connect-timeout 2 --max-time 4 --max-filesize 4096 -w '\\nMETA %{http_code} %{local_ip}' '" ..
        url .. "' 2>/dev/null && printf ' OK'")
    local body, local_ip = response:match("^(.*)\nMETA 200 (%S+) OK$")
    if not body or literal(local_ip, family) ~= source then return end
    if provider[1] == "Cloudflare" then body = ("\n" .. body .. "\n"):match("\nip=([^\r\n]+)\r?\n") end
    return literal(body and body:match("^%s*(%S+)%s*$"), family)
end

local function probe(slot, family, device)
    local source = M.source(device, family)
    local key = binding(slot, family, device, source)
    if not key then return end
    local major, minor = output("curl --version"):match("^curl (%d+)%.(%d+)")
    local modern = major and (tonumber(major) > 8 or (tonumber(major) == 8 and tonumber(minor) >= 9))
    local found = {}
    for round = 1, 2 do
        for _, provider in ipairs(providers) do
            if fs.access(run .. "removing") then return end
            local value = lookup(provider, family, device, source, modern)
            if value then
                found[value] = found[value] or {}
                found[value][provider[1]] = true
            end
        end
    end
    if binding(slot, family, device, M.source(device, family)) ~= key then return end
    local path, now = cache(slot, family), os.time()
    local data = read(path, key)
    prune(data, now)
    data.checked = now
    for address, hits in pairs(found) do
        data.seen[address] = data.seen[address] or {}
        for provider in pairs(hits) do data.seen[address][provider] = now end
    end
    if fs.writefile(path .. ".new", json.stringify(data)) then fs.rename(path .. ".new", path) end
end

local slot, family, device = ...
if (slot == "1" or slot == "2") and (family == "4" or family == "6") then
    probe(slot, tonumber(family), device)
end
return M
