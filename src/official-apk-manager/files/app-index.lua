local fs = require "nixio.fs"
local nixio = require "nixio"
local json = require "luci.jsonc"
local M = {}
local db = "/lib/apk/db/installed"
local state = "/tmp/nradio-apk-manager"
local index = state.."/installed-apps.json"

local function stamp()
    local s = assert(fs.stat(db))
    return table.concat({"3", s.ino, s.size, s.mtime, s.ctime}, "/")
end

local function scan()
    local rom, apps = {}, {}
    local stock = assert(io.open("/rom"..db))
    for line in stock:lines() do
        if line:sub(1,2) == "P:" then rom[line:sub(3)] = true end
    end
    stock:close()
    local file = assert(io.open(db))
    local pkg, dir
    local function finish()
        if pkg and (#pkg.files > 0 or pkg.name:match("^luci%-app%-")) then apps[#apps+1] = pkg end
    end
    for line in file:lines() do
        local tag = line:sub(1,2)
        if tag == "P:" then
            finish()
            local name = line:sub(3)
            pkg = (not rom[name] or name:match("^luci%-app%-")) and name:match("^[%w][%w+._-]*$") and {name=name,stock=rom[name],files={}} or nil
            dir = ""
        elseif pkg then
            if tag == "V:" then pkg.version = line:sub(3)
            elseif tag == "T:" then pkg.description = line:sub(3)
            elseif tag == "m:" then pkg.maintainer = line:sub(3)
            elseif tag == "F:" then dir = line:sub(3)
            elseif tag == "R:" then
                local name = line:sub(3)
                if ((dir == "usr/lib/lua/luci/controller" or dir:match("^usr/lib/lua/luci/controller/")) and name:match("%.lua$"))
                    or (dir == "usr/share/luci/menu.d" and name:match("%.json$")) then
                    pkg.files[#pkg.files+1] = "/"..dir.."/"..name
                end
            end
        end
    end
    finish()
    file:close()
    table.sort(apps,function(a,b) return a.name < b.name end)
    return apps
end

function M.read(force)
    for _=1,3 do
        local before = stamp()
        if not force then
            local saved = json.parse(fs.readfile(index) or "{}")
            if saved and saved.stamp == before and type(saved.apps) == "table" then return saved.apps end
        end
        local apps = scan()
        if before == stamp() then
            if not fs.stat(state) then fs.mkdir(state,"0700") end
            local tmp = index.."."..nixio.getpid()
            local out = assert(io.open(tmp,"w"))
            assert(out:write(json.stringify({stamp=before,apps=apps})))
            assert(out:close())
            assert(os.rename(tmp,index))
            return apps
        end
    end
    error("APK database changed during application indexing")
end

return M
