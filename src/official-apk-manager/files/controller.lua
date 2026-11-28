module("luci.controller.nradio_adv.nrpackages", package.seeall)

local http = require "luci.http"
local fs = require "nixio.fs"
local json = require "luci.jsonc"
local worker = "/usr/libexec/nradio-apk/transaction"
local state = "/tmp/nradio-apk-manager/"
local page_size = 25
local config = "/etc/nradio-apk-manager/"

function index()
    modifier(function() require("luci.model.nradio_apk_store").attach() end)
    local base = {"nradioadv", "system", "nrpackages"}
    local p = entry(base, template("nrpackages"), "软件包管理", 89, true)
    p.show = true
    p.icon = "nradio-appcenter"
    for _, name in ipairs({"list", "sources", "apps", "job", "preview", "apply", "propose", "activate", "cdn", "cdn_probe", "cdn_setting"}) do
        local path = {base[1], base[2], base[3], name}
        local target = (name == "list" or name == "sources" or name == "apps" or name == "job" or name == "cdn") and call(name) or post(name)
        entry(path, target, nil, nil, true).leaf = true
    end
end

local function reply(data)
    http.header("Cache-Control", "no-store")
    http.prepare_content("application/json")
    http.write_json(data)
end

-- Lua 5.1 io.popen() does not reliably expose the exit code on this firmware.
local function command(args)
    local words = {}
    for i, arg in ipairs(args) do words[i] = "'" .. arg:gsub("'", "'\\''") .. "'" end
    local p = io.popen("LC_ALL=C " .. table.concat(words, " ") .. " 2>&1; printf '\\n@rc=%d' $?")
    if not p then return nil, "无法启动命令" end
    local output = p:read("*a"); p:close()
    local body, rc = output:match("^(.*)\n@rc=(%d+)$")
    if rc ~= "0" then return nil, (body or output):sub(-6000) end
    return body
end

local function pkgname(s)
    return type(s) == "string" and #s <= 128 and s:match("^[%w][%w%+%._%-]*$")
end

local function download_settings()
    local model=require "luci.model.nradio_store_cdn"
    local installed=fs.access("/usr/share/openclash/openclash_core.sh") or false
    local enabled=installed and require("luci.model.uci").cursor():get("openclash","config","github_address_mod")==model.clash_prefix
    return {selected=model.selected().id,providers=model.providers,coreInstalled=installed,coreEnabled=enabled}
end

function apps()
    local data=require("luci.model.nradio_apk_store").apps()
    if http.formvalue("downloads")=="1" then data.downloads=download_settings() end
    reply(data)
end

function cdn() reply(download_settings()) end

function cdn_probe()
    local model=require "luci.model.nradio_store_cdn"
    local provider=model.provider(http.formvalue("provider"))
    if not provider then return reply({error="未知下载线路。"}) end
    local out=command({"curl","-fsS","--proto","=https","--connect-timeout","3","--max-time","5","-o","/dev/null",
        "-w","%{http_code} %{time_starttransfer}",model.url(provider,model.catalog)})
    local seconds=out and tonumber(out:match("^200 ([%d.]+)$"))
    reply({ok=seconds~=nil, ms=seconds and math.floor(seconds*1000+0.5)})
end

function cdn_setting()
    local what, value=http.formvalue("setting"),http.formvalue("value")
    if not ((what=="provider" and require("luci.model.nradio_store_cdn").provider(value)) or
        (what=="clash" and (value=="on" or value=="off"))) then return reply({error="无效的下载设置。"}) end
    local out,err=command({worker,"setting",what,value})
    if not out then return reply({error=err}) end
    cdn()
end

local function query(from, fields, patterns)
    local args = {"/usr/libexec/nradio-apk/apk","--no-network","query","--format","json","--from",from,"--fields",fields,"--match","name","--"}
    -- apk adds explicit -X repositories even to --from installed queries.
    if from=="installed" then
        args[1]="/usr/bin/apk"
        table.insert(args,2,"/dev/null")
        table.insert(args,2,"--repositories-file")
    elseif fields~="name" then
        table.insert(args,#args,"--all-matches")
    end
    for _, s in ipairs(patterns) do args[#args+1] = s end
    local out, err = command(args)
    if not out then return nil, err end
    -- apk can warn about a missing index on stderr before returning a JSON array.
    local body = out:match("^%s*(%[.*%])%s*$") or out:match("\n(%[.*%])%s*$")
    local rows = body and json.parse(body)
    if type(rows) ~= "table" then return nil, "无法读取 APK 查询结果" end
    return rows
end

local function appcenter_packages()
    local found = {}
    require("luci.model.uci").cursor():foreach("appcenter", "package_list", function(s)
        if s.pkg_name then found[s.pkg_name] = true end
    end)
    return found
end

function list()
    local from = http.formvalue("scope") == "installed" and "installed" or "repositories"
    local term = http.formvalue("q") or ""
    if #term > 128 or term:find("[^%w%+%._%-]") then return reply({error="请输入软件包名称或其中一部分"}) end
    local rows, err = query(from, "name", {term == "" and "*" or "*" .. term .. "*"})
    if not rows then return reply({error=err}) end
    local names, seen = {}, {}
    for _, v in ipairs(rows) do
        if pkgname(v.name) and not seen[v.name] then names[#names+1]=v.name; seen[v.name]=true end
    end
    table.sort(names)
    local pages = math.max(1, math.ceil(#names/page_size))
    local page = math.min(pages, math.max(1, math.floor(tonumber(http.formvalue("page")) or 1)))
    local items, part = {}, {}
    for i=(page-1)*page_size+1, math.min(page*page_size,#names) do part[#part+1]=names[i] end
    if #part > 0 then
        local fields = "name,version,description,installed-size,maintainer,url"
        local installed, e1 = query("installed", fields, part)
        local available, e2 = query("repositories", fields..",depends", part)
        if not installed or not available then return reply({error=e1 or e2}) end
        local im, am, managed = {}, {}, appcenter_packages()
        local store = require "luci.model.nradio_store_list"
        local entries = store.by_package(store.load())
        for _,v in ipairs(installed) do im[v.name]=v end
        local kernelRows = query("installed","version",{"kernel"})
        local kernelVersion = kernelRows and kernelRows[1] and kernelRows[1].version
        local matched = {}
        for _,v in ipairs(available) do
            local fits = v.name=="luci-compat" and v.version=="26.323.35969~aed35fe-r2"
            if v.name:match("^kmod%-") then
                for _,dep in ipairs(v.depends or {}) do
                    if dep=="kernel="..(kernelVersion or "") then fits=true; break end
                end
            end
            if not matched[v.name] then am[v.name]=v; matched[v.name]=fits end
        end
        for _,n in ipairs(part) do
            local i,a=im[n],am[n]
            local v=(from=="installed" and i or a) or i or a
            local kernel
            if a and n:match("^kmod%-") then
                for _, dep in ipairs(a.depends or {}) do kernel=dep:match("^kernel=(.+)$"); if kernel then break end end
            end
            local app = entries[n]
            local homepage = v and v.url
            if app then homepage = app.homepage end
            if v then items[#items+1]={name=n, current=i and i.version, candidate=a and a.version,
                author=app and app.author, publisher=app and app.publisher, maintainer=v.maintainer,
                homepage=homepage, migrationSource=app and app.migrationSource,
                kernel=kernel, description=v.description, size=v["installed-size"], managed=managed[n] or n=="luci-app-nradio-apk-manager"} end
        end
    end
    reply({items=items, total=#names, page=page, pages=pages})
end

local function urls(contents)
    local result = {}
    for line in (contents or ""):gmatch("[^\r\n]+") do
        line = line:gsub("%s*#.*$", ""):match("^%s*(.-)%s*$")
        if line ~= "" then result[#result+1] = line:gsub("(://)[^/@%s]+@", "%1***@"):gsub("%?.*$","") end
    end
    return result
end

function sources()
    local paths, official = {"/etc/apk/repositories"}, {}
    for f in fs.glob("/etc/apk/repositories.d/*.list") or function() end do paths[#paths+1]=f end
    table.sort(paths)
    for _,p in ipairs(paths) do
        for _,url in ipairs(urls(fs.readfile(p))) do official[#official+1]=url end
    end
    local profile = fs.readfile(config.."profile") or ""
    local mode = profile:match("^# ([^\n]+)")
    local custom = mode == "custom" and profile or fs.readfile(config.."custom.list")
    local feeds39 = urls(fs.readfile("/usr/share/nradio-apk/39.list"))
    for preset,feeds in pairs({official=official, ["39"]=feeds39}) do
        for _,url in ipairs(urls(fs.readfile(config.."kmods-"..preset..".list"))) do feeds[#feeds+1]=url end
        feeds[#feeds+1]="/usr/share/nradio-apk/modules/packages.adb"
        feeds[#feeds+1]="/usr/share/nradio-apk/compat/packages.adb"
    end
    local stat = fs.statvfs("/overlay")
    local installed = query("installed","version",{"kernel"})
    reply({mode=mode or "", official=official, feeds39=feeds39, custom=urls(custom),
        arch=(fs.readfile("/etc/apk/arch") or ""):match("%S+"), kernel=(fs.readfile("/proc/sys/kernel/osrelease") or ""):match("%S+"),
        kernelPackage=installed and installed[1] and installed[1].version, free=stat and stat.bavail*(stat.frsize or stat.bsize)})
end

function propose()
    local mode, lines = http.formvalue("mode"), {}
    if mode == "custom" then
        local input = http.formvalue("urls") or ""
        if #input > 4096 then return reply({error="源地址总长度超过 4096 字节。"}) end
        local seen = {}
        for raw in input:gmatch("[^\r\n]+") do
            local url = raw:match("^%s*(.-)%s*$")
            if url ~= "" then
                local host, path = url:match("^https?://([^/]+)/?(.*)$")
                if not host or not host:match("^[%w%.%-%[%]:]+$") or url:find("[%c%s@?#]") or #url>512 then
                    return reply({error="每行填写一个 HTTP 或 HTTPS 软件源地址，去掉账号、查询参数和片段。"})
                end
                if not seen[url] then lines[#lines+1]=url; seen[url]=true end
            end
        end
        if #lines < 1 or #lines > 16 then return reply({error="请填写 1 到 16 个软件源地址。"}) end
    elseif mode ~= "official" and mode ~= "39" then return reply({error="请选择软件源。"}) end
    local ticket, err = command({worker, "propose", mode, table.concat(lines, "\n")})
    reply(ticket and {ticket=ticket:match("%S+")} or {error=err})
end

function activate()
    local ticket = http.formvalue("ticket") or ""
    if #ticket ~= 36 or not ticket:match("^[a-f0-9%-]+$") then return reply({error="请重新选择软件源。"}) end
    local id, err = command({worker,"start","configure",ticket})
    reply(id and {id=id:match("%S+")} or {error=err})
end

local function operation(action)
    local op, pkg = http.formvalue("op"), http.formvalue("pkg") or ""
    if (op == "update" or op == "store-sync" or op=="core-update") and action == "start" then pkg=""
    elseif not (op=="add" or op=="del" or op=="upgrade" or op=="store-add" or op=="store-upgrade" or op=="store-del") or not pkgname(pkg) then
        return reply({error="无效的软件包操作"})
    elseif (pkg=="luci-app-nradio-apk-manager" and op~="store-upgrade") or
        (appcenter_packages()[pkg] and op~="store-upgrade" and not (op=="store-add" and pkg=="luci-app-nradio-dual-pdu")) then
        return reply({error="该插件在原厂应用中心登记，请通过应用中心管理。"})
    end
    local out, err = command({worker, action, op, pkg, http.formvalue("digest") or ""})
    if not out then return reply({error=err}) end
    if action=="preview" then
        local digest, plan = out:match("^([0-9a-f]+)\n(.*)$")
        if not digest then return reply({error="无法生成安装预览"}) end
        reply({digest=digest, plan=plan})
    else reply({id=out:match("%S+")}) end
end
function preview() return operation("preview") end
function apply() return operation("start") end

function job()
    local id = (fs.readfile(state.."id") or ""):match("%S+")
    if not id then return reply({active=false}) end
    local code = tonumber((fs.readfile(state.."code") or ""))
    local stopped = code == nil and command({"flock","-n",state.."lock","true"}) ~= nil
    if stopped then code = tonumber((fs.readfile(state.."code") or "")) or -1 end
    local f = io.open(state.."log", "r")
    local log = ""
    if f then
        local n=f:seek("end") or 0; f:seek("set", math.max(0,n-6000)); log=f:read("*a") or ""; f:close()
    end
    if code == -1 then log=log.."\n任务进程已经退出，请检查已安装状态。" end
    local stage,path=(fs.readfile(state.."progress") or ""):match("^([^\n]+)\n([^\n]*)\n$")
    local progress={stage=stage}
    if path and path~="" then
        progress.bytes=fs.stat(path,"size") or 0
        local headers=(fs.readfile(state.."headers") or ""):lower()
        local total
        for line in headers:gmatch("[^\r\n]+") do
            if line:match("^http/") then total=nil
            else total=tonumber(line:match("^content%-length:%s*(%d+)")) or total end
        end
        progress.total=total
    elseif code==nil then
        local file=io.open(state.."apk-progress","r")
        if file then
            local n=file:seek("end"); file:seek("set",math.max(0,n-256))
            local cur,max,phase=file:read("*a"):match("(%d+)/(%d+) (%a+)\n$"); file:close()
            if cur and tonumber(max)>0 then
                progress.percent=math.min(100,math.floor(100*tonumber(cur)/tonumber(max)))
                if phase=="download" then progress.stage="下载软件包和依赖" end
            end
        end
    end
    local finished = code == 0 and fs.stat(state.."code", "mtime")
    local completedAgo = finished and math.max(0, os.time() - finished) or nil
    reply({id=id, completedAgo=completedAgo, active=code==nil, code=code, log=log, progress=progress, indexPending=fs.access(state.."index-pending") or false,
        op=(fs.readfile(state.."operation") or ""):match("%S+"), pkg=(fs.readfile(state.."package") or ""):match("%S+")})
end
