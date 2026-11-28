module("luci.controller.nradio_adv.nradblock",package.seeall)
local http = require "luci.http"
local util = require "luci.util"
local service = "adblock-fast"
function index()
    local p=entry({"nradioadv","system","nradblock"},template("nradblock"),"AdBlock Fast",88,true)
    p.show=true
    entry({"nradioadv","system","nradblock","status"},call("status"),nil,nil,true).leaf=true
    entry({"nradioadv","system","nradblock","action"},post("action"),nil,nil,true).leaf=true
    entry({"nradioadv","system","nradblock","rules"},cbi("nradblock-rules"),nil,nil,true).leaf=true
end
local function reply(data)
    http.header("Cache-Control","no-store")
    http.prepare_content("application/json")
    http.write_json(data)
end
function status()
    local response=util.ubus("luci.adblock-fast","getInitStatus",{name=service})
    local v=response and response[service]
    if not v then return reply({error="AdBlock Fast 状态接口无响应，请检查服务包与 rpcd。"}) end
    reply({version=v.version,enabled=v.enabled,running=v.running,status=v.status,entries=v.entries,dns=v.dns,message=v.message})
end
function action()
    local a=http.formvalue("action")
    local allowed={enable=true,disable=true,start=true,stop=true,dl=true}
    if not allowed[a] then return reply({error="操作无效。"}) end
    local result=util.ubus("luci.adblock-fast","setInitAction",{name=service,action=a})
    if result and result.result then reply({ok=true}) else reply({error="服务未接受该操作。"}) end
end
