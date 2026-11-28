-- Run with the stock Lua 5.1 interpreter and luci.ip / luci.jsonc installed.
local helper = assert(arg[1], "pass the path to public-ips.lua")
local fs = require "nixio.fs"
local observed, now, calls, source, response, generation = {}, 200000, 0, "10.0.0.2", "mixed", "session1"
os.time = function() return now end
fs.readfile = function(path)
    if path:match("/ifindex$") then return "7" end
    if path:match("/session%-") then return generation end
    return observed[path]
end
fs.writefile = function(path, value) observed[path] = value; return true end
fs.rename = function(src, dst) observed[dst], observed[src] = observed[src], nil; return true end
io.popen = function(command)
    local output = ""
    if command:match("^ip ") then
        output = "7: eth3 inet " .. source .. "/24 scope global eth3"
    elseif command == "curl --version" then
        output = "curl 8.19.0"
    else
        assert(command:find("--interface 'ifhost!eth3!" .. source .. "'", 1, true))
        calls = calls + 1
        local body, local_ip = "198.51.100.10", source
        if command:find("cdn-cgi", 1, true) then
            body = "fl=123\nip=198.51.100.11\ntls=TLSv1.3\n"
        elseif command:find("ident.me", 1, true) then
            local_ip = "10.0.0.3"
            body = "192.0.2.99"
        elseif command:find("ifconfig.me", 1, true) then
            body = "<html>192.0.2.99</html>"
        elseif command:find("icanhazip", 1, true) then
            body = "2001:db8::42"
        elseif command:find("ipify", 1, true) and calls > 6 then
            body = "198.51.100.12"
        end
        if response == "mixed" then output = body .. "\nMETA 200 " .. local_ip .. " OK" end
        if response == "reconnect" and calls == 12 then generation = "session2" end
    end
    return {read=function() return output end, close=function() end}
end
local function sample()
    calls = 0
    assert(loadfile(helper))("1","4","eth3")
    assert(calls == 12)
end
local m = dofile(helper)
local function result() return m.status(1,4,"eth3",source) end
assert(result().checked == 0)
sample()
local rows = result().rows
assert(#rows == 3 and rows[1].ip == "198.51.100.10" and rows[1].current)
assert(table.concat(rows[1].sources, ",") == "IPIP,ipify")
assert(rows[2].sources[1] == "Cloudflare" and rows[3].sources[1] == "ipify")
now, response = now + 300, "offline"
sample()
assert(#result().rows == 3 and not result().rows[1].current)
assert(m.status(2,4,"eth3",source).checked == 0 and m.status(1,6,"eth3","").checked == 0)
assert(m.status(1,4,"eth3","10.0.0.9").checked == 0)
now = now + 3300
assert(#result().rows == 0)
response = "reconnect"
sample()
assert(result().checked == 0)
print("multi-IP, source checks, history, expiry and reconnect: OK")
