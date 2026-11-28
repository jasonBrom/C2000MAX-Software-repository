local fs = require "nixio.fs"
local json = require "luci.jsonc"
local dsp = require "luci.dispatcher"
local M = {}

local function node_at(path)
    local n = dsp.context.tree
    for key in path:gmatch("[^/]+") do n = n and n.nodes and n.nodes[key] end
    return n
end

function M.apps()
    local native, items, installed = {}, {}, {}
    local cursor = require("luci.model.uci").cursor()
    local groups = {}
    cursor:foreach("appcenter","package",function(g)
        if g.status=="1" or g.status=="2" then groups[g.name]=true end
    end)
    cursor:foreach("appcenter","package_list",function(p)
        if groups[p.parent] and p.name then
            native[p.name]=true
            if p.pkg_name and p.pkg_name~="" then native[p.pkg_name]=true end
        end
    end)
    if native["luci-app-nradio-adblock-fast"] then native["luci-app-adblock-fast"]=true end
    local routes = json.parse(fs.readfile("/tmp/luci-indexpath") or "{}") or {}
    local store = require "luci.model.nradio_store_list"
    local catalog, _, revision = store.load()
    local entries = store.by_package(catalog)
    for _,pkg in ipairs(require("luci.model.nradio_apk_index").read()) do
        installed[pkg.name]=pkg.version
        if not native[pkg.name] and not pkg.stock then
            local entry = entries[pkg.name]
            if entry then pkg.author, pkg.publisher, pkg.logo, pkg.inStore = entry.author, entry.publisher, entry.logo, true end
            for _,file in ipairs(pkg.files) do
                local entry=routes[file]
                if type(entry)=="table" and type(entry[1])=="string" and entry[1]:match("^[%w_+./-]+$") then
                    local path=entry[1]
                    local node=node_at(path)
                    while node do
                        local parent=path:match("^(.+)/[^/]+$")
                        local n=parent and node_at(parent)
                        if not n or n.path~=file or not n.title or not n.target then break end
                        path,node=parent,n
                    end
                    if node and node.target and (not pkg.route or #path < #pkg.route) then
                        pkg.route,pkg.title=path,node.title
                    end
                elseif file:match("^/usr/share/luci/menu%.d/") then
                    local menu=json.parse(fs.readfile(file) or "{}") or {}
                    for path,m in pairs(menu) do
                        if type(m)=="table" and type(m.title)=="string" and path:match("^[%w_+./-]+$") then
                            local n=node_at(path)
                            if n and n.target and (not pkg.route or #path<#pkg.route) then
                                pkg.route,pkg.title=path,m.title
                            elseif not pkg.title then pkg.title=m.title end
                        end
                    end
                end
            end
            pkg.files=nil
            items[#items+1]=pkg
        end
    end
    local manager={pkg=store.manager,current=installed[store.manager]}
    local plugins={}
    for _,app in ipairs(catalog) do
        app.current=installed[app.pkg]
        app.managed=native[app.pkg] or false
        if app.current and app.current~=app.version and app.current:match("^[%w%.+:_~%-]+$") and app.version:match("^[%w%.+:_~%-]+$") then
            local util=require "luci.util"
            app.upgradable=util.exec("/usr/bin/apk version -t '"..app.current.."' '"..app.version.."'"):match("^<")~=nil
        end
        if app.pkg==store.manager then manager=app else plugins[#plugins+1]=app end
    end
    return {installed=items, catalog=plugins, manager=manager, revision=revision}
end

-- The stock dispatcher marks registered app routes as inner pages even outside an iframe.
-- Stock uhttpd does not reliably pass frame metadata to Lua CGI. Links we open
-- as full pages are marked. Bookmarks and native dialogs can detect their context.
function M.attach()
    local http=require "luci.http"
    local path=http.getenv("PATH_INFO") or ""
    local store=path:match("^/nradioadv/system/appcenter/?$")
    local clash=path=="/admin/services/openclash" or path:match("^/admin/services/openclash/")
    local plugin_page=(path:match("^/nradioadv/") or path:match("^/admin/")) and http.getenv("REQUEST_METHOD")=="GET"
    if not plugin_page and not store and not clash then return end
    local tpl=require "luci.template"
    local original=tpl.Template.render
    local rendered=false
    tpl.Template.render=function(self, scope)
        scope=scope or getfenv(2)
        local registered_page=false
        if plugin_page and self.name=="header" and dsp._INNTER_PAGE and not dsp._CHANNEL and dsp.context.authsession then
            registered_page=true
            dsp._INNTER_PAGE=http.formvalue("nr_nav")~="full"
        end
        if store and self.name=="footer" and not rendered and dsp.context.authsession then
            rendered=true
            local initial=json.stringify(M.apps().installed):gsub("<","\\u003c")
            tpl.render("nrpackages-native-store",{initial=initial})
        end
        original(self,scope)
        if registered_page then
            http.write([[<script>(function(){const url=new URL(location.href),full=window.self===window.top;
if(full===(url.searchParams.get('nr_nav')==='full'))return;
if(full)url.searchParams.set('nr_nav','full');else url.searchParams.delete('nr_nav');
location.replace(url.href);})();</script>]])
        end
        if clash and self.name=="header" and not rendered and dsp.context.authsession then
            rendered=true
            local parent=node_at("admin/services/openclash")
            local tabs={}
            for key,n in pairs(parent and parent.nodes or {}) do
                if n.title and n.order and n.target and key:match("^[%w_-]+$") then
                    tabs[#tabs+1]={key=key,title=n.title,order=n.order}
                end
            end
            table.sort(tabs,function(a,b) return a.order<b.order end)
            tpl.render("nrpackages-clash-nav",{tabs=tabs,active=path:match("/openclash/([^/]+)") or "client"})
        end
    end
end

return M
