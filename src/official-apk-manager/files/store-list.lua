local fs = require "nixio.fs"
local json = require "luci.jsonc"
local M = {
    manager = "luci-app-nradio-apk-manager",
    builtin = "/usr/share/nradio-apk/store",
    cache = "/etc/nradio-apk-manager/store-v1"
}

local function read(path)
    local raw = fs.readfile(path)
    if raw then return json.parse(raw) end
end

function M.valid(data)
    if type(data) ~= "table" or data.schema ~= 1 or data.firmware ~= "nradio-3.0.1" or
        data.architecture ~= "aarch64_cortex-a53" or type(data.revision) ~= "number" or
        data.revision < 1 or data.revision >= 1e9 or data.revision ~= math.floor(data.revision) or
        type(data.apps) ~= "table" or #data.apps > 256 then return false end
    local seen, entries = {}, {}
    if data.manager~=nil then
        if type(data.manager)~="table" or data.manager.pkg~=M.manager then return false end
        entries[1]=data.manager
    end
    for _,app in ipairs(data.apps) do entries[#entries+1]=app end
    for _,a in ipairs(entries) do
        if type(a) ~= "table" or type(a.pkg) ~= "string" or not a.pkg:match("^luci%-app%-[a-z0-9][a-z0-9+%.%-]*$") or
            seen[a.pkg] or (a.pkg==M.manager and a~=data.manager) or type(a.version) ~= "string" or
            type(a.title) ~= "string" or type(a.publisher) ~= "string" or type(a.description) ~= "string" or
            (a.author ~= nil and (type(a.author) ~= "string" or a.author == "")) or
            (a.migrationSource ~= nil and (type(a.migrationSource) ~= "string" or not a.migrationSource:match("%S") or
                type(a.author) ~= "string" or not a.author:match("%S"))) or
            (a.homepage ~= nil and (type(a.homepage) ~= "string" or not a.homepage:match("^https://[^%c%s]+$"))) or
            not a.version:match("^%d[%w%.+_~%-]*$") or type(a.identity) ~= "string" or #a.identity ~= 30 or
            not a.identity:match("^Q1[%w+/]+=$") or type(a.sha256) ~= "string" or #a.sha256 ~= 64 or
            not a.sha256:match("^[0-9a-f]+$") or type(a.url) ~= "string" or not a.url:match("^https://[^%c%s]+$") or
            (a.assetApi and (type(a.assetApi) ~= "string" or not a.assetApi:match("^https://[^%c%s]+$"))) or
            type(a.route) ~= "string" or not a.route:match("^[%w_+/%-]+$") or
            not (a.route:match("^admin/") or a.route:match("^nradioadv/")) or
            (a.status ~= "active" and a.status ~= "maintenance") or
            (a.status == "maintenance" and type(a.maintenanceReason) ~= "string") then return false end
        seen[a.pkg] = true
    end
    return true
end

function M.load()
    local builtin = assert(read(M.builtin .. "/apps.json"))
    local revision = (fs.readfile(M.cache .. "/current") or ""):match("^(%d+)\n$")
    if revision then
        local dir = M.cache .. "/" .. revision
        local data = read(dir .. "/apps.json")
        if M.valid(data) and tostring(data.revision) == revision and fs.access(dir .. "/packages.adb") then
            local embedded = M.by_package(builtin)
            for _,a in ipairs(data.apps) do
                local original = embedded[a.pkg]
                local same = original and original.sha256 == a.sha256
                if original and not a.logo then a.logo = original.logo end
                a.bundled = (same and original.bundled) or false
                if same and not a.githubPath then a.githubPath = original.githubPath end
                -- The first published snapshot predates author and homepage fields.
                if data.revision == 1 and same then
                    a.author = a.author or original.author
                    a.homepage = a.homepage or original.homepage
                end
            end
            if data.manager then data.apps[#data.apps+1]=data.manager end
            return data.apps, dir, data.revision
        end
    end
    return builtin, M.builtin, 0
end

function M.by_package(apps)
    local by_name = {}
    for _,app in ipairs(apps) do by_name[app.pkg] = app end
    return by_name
end

return M
