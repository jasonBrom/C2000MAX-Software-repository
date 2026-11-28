module("luci.controller.nradio_adv.nrdual",package.seeall)
local RUN="/tmp/nradio-pdu/"
local CFG="/etc/nradio-pdu/"
local LIB="/usr/lib/nradio-pdu/"
local fs=require "nixio.fs"
local util=require "luci.util"
local http=require "luci.http"
local json=require "luci.jsonc"
local dns=dofile(LIB.."dns.lua")
local public_ips=dofile(LIB.."public-ips.lua")
function index()
    local p=entry({"nradioadv","network","nrdual"},template("nrdual"),"双 PDU 分流",68,true)
    p.show=true
    p.icon="nradio-routes"
    modifier(function()
        local advanced = node("nradio", "advanced")
        if advanced.target and advanced.target.view == "nradio_adv/index" then
            advanced.target = template("nrdual-advanced")
        end
    end)
    entry({"nradioadv","network","nrdual","status"},call("status"),nil,nil,true).leaf=true
    entry({"nradioadv","network","nrdual","hits"},call("hits"),nil,nil,true).leaf=true
    entry({"nradioadv","network","nrdual","action"},post("action"),nil,nil,true).leaf=true
end
local function respond(v)
    http.header("Cache-Control","no-store")
    http.prepare_content("application/json"); http.write_json(v)
end
local function read(path) return ((fs.readfile(path) or ""):gsub("%s+$","")) end
function hits()
    local policy=fs.readfile(CFG.."policy") or "priority 0 -\n"
    local indices,rows,index={},{},0
    for line in policy:gmatch("[^\n]+") do
        local kind=line:match("^%s*(%w+)")
        if kind and kind~="priority" then
            if kind~="protect" and kind~="device" then
                rows[#rows+1]={v4=0,v6=0};indices[index]=rows[#rows]
            end
            index=index+1
        end
    end
    for _,pair in ipairs({{"iptables","v4"},{"ip6tables","v6"}}) do
        local listing=util.exec(pair[1].." -t mangle -S NPDU_PICK -v 2>/dev/null")
        if not listing:find("-N NPDU_PICK",1,true) then return respond({ok=false,message="分流链未就绪"}) end
        local pending
        for line in listing:gmatch("[^\n]+") do
            local id=line:match("npdu_rule_(%d+)") or (pending and line:find("-j RETURN",1,true) and pending)
            local row=indices[tonumber(id)]
            if row then row[pair[2]]=tonumber(line:match(" %-c (%d+) ")) or 0 end
            pending=line:match(" %-j NPDU_X(%d+)_")
        end
    end
    respond({ok=true,policy=policy,rows=rows})
end
local function terminals()
    local clients, bymac, names, addresses = {}, {}, {}, {}
    local function mac_key(mac)
        if type(mac)=="string" and mac:match("^%x%x:%x%x:%x%x:%x%x:%x%x:%x%x$") then return mac:lower() end
    end
    local function remember(mac, name)
        if mac and type(name)=="string" and name:match("%S") and name~="*" and name:lower()~="unknown"
            and name:lower()~=mac and not name:match("^%d+%.%d+%.%d+%.%d+$") and not name:match("^[%x:]*:[%x:]+$") then
            names[mac]=name
        end
    end
    local function client(mac, ip)
        if not mac then return end
        local c=bymac[mac]
        if not c then c={mac=mac,ip=""}; bymac[mac]=c; clients[#clients+1]=c end
        if type(ip)=="string" and ip~="" and ip~="0.0.0.0" then
            addresses[ip]=mac
            if c.ip=="" or (c.ip:find(":",1,true) and not ip:find(":",1,true)) then c.ip=ip end
        end
    end
    for line in read("/tmp/dhcp.leases"):gmatch("[^\n]+") do
        local mac,ip,name=line:match("^%S+%s+(%S+)%s+(%S+)%s+(%S+)")
        mac=mac_key(mac); client(mac,ip); remember(mac,name)
    end
    for line in util.exec("ip neigh show dev br-lan 2>/dev/null"):gmatch("[^\n]+") do
        local ip,mac=line:match("^(%S+)%s+lladdr%s+(%S+)")
        if not line:match("FAILED$") then client(mac_key(mac),ip) end
    end
    local inventory=util.ubus("terminal","all",{}) or {}
    for _,entry in ipairs(inventory.list or {}) do remember(mac_key(entry.mac),entry.hostname) end
    local active=util.ubus("infocd","terminal",{}) or {}
    for key,entry in pairs(active.client or {}) do
        local mac=mac_key(entry.mac or key)
        if tonumber(entry.exsit)~=0 then client(mac,entry.ipaddr) end
        remember(mac,entry.hostname)
    end
    require("luci.model.uci").cursor():foreach("cloudd_cli","client",function(entry)
        remember(mac_key(entry.mac),entry.name)
    end)
    for _,c in ipairs(clients) do c.name=names[c.mac] or "" end
    return clients,names,addresses
end
function status()
    local pairs=util.exec(LIB.."npdu interfaces 2>/dev/null")
    local first,second=pairs:match("^([%w_-]+)%s*([%w_-]*)")
    local list={}
    for i,name in ipairs({first or "",second or ""}) do
        local b="/sys/class/net/"..name.."/"
        local found=name~=""
        local function num(k) return tonumber(read(b.."statistics/"..k.."_bytes")) or 0 end
        local v4,v6=public_ips.source(name,4),public_ips.source(name,6)
        local observed4=public_ips.status(i,4,name,v4)
        local observed6=public_ips.status(i,6,name,v6)
        local function latest(observed)
            local row=observed.rows[1]
            return row and row.current and row.ip or ""
        end
        local qos,down,up={},nil,nil
        if v4~="" or v6~="" then
            for _,kind in ipairs({"eps","five"}) do
                for line in read(RUN.."qos-"..kind):gmatch("[^\n]+") do
                    local id,class,dl,ul=line:match("^(%d+) (%d+) (%d+) (%d+)$")
                    if tonumber(id)==i then
                        qos[#qos+1]=(kind=="five" and "5QI " or "QCI ")..class
                        if kind=="five" and tonumber(dl)>0 and tonumber(ul)>0 then
                            down,up=tonumber(dl),tonumber(ul)
                        end
                    end
                end
            end
        end
        list[i]={name=name,up=v4~="" or v6~="",v4=v4,v6=v6,rx=found and num("rx") or 0,tx=found and num("tx") or 0,
            qos=table.concat(qos," · "),down_kbps=down,up_kbps=up,
            observed4=observed4,observed6=observed6,public4=latest(observed4),public6=latest(observed6)}
    end
    local clients,names,addresses=terminals()
    local apn=read(CFG.."apn")
    local proto,name=apn:match('^2,"([A-Z0-9]+)","([%w.%-]*)"$')
    local sample
    if http.formvalue("topology")=="1" then
        local config={lan="br-lan",links={},clients=addresses}
        for i,p in ipairs(list) do config.links[i]={device=p.name,v4=p.v4,v6=p.v6} end
        local input=json.stringify(config)
        if #input<=96000 then
            sample=json.parse(util.exec(LIB.."topology '"..input:gsub("'","'\\''").."' 2>/dev/null"))
        end
        if not sample then sample={error="设备计数暂不可用"} end
    end
    local pid=read(RUN.."enable-pid")
    local working=pid:match("^%d+$") and fs.access("/proc/"..pid) or false
    local probe_pid=read(RUN.."probe.pid")
    local probing=probe_pid:match("^%d+$") and fs.access("/proc/"..probe_pid) or false
    local c=require("uci").cursor()
    local fb=read(CFG.."fallback6")
    respond({dns=dns.status(c,fs.readfile),lan4=c:get("dhcp","nrdual_lan4","enabled")=="1",fallback6=(fb=="allow" or fb=="block") and fb or "inherit",
        usb_backup=fs.access(CFG.."usb-init/count") or false,enabling=working,probing=probing,enable_error=read(RUN.."enable-error"),time=os.time(),links=list,clients=clients,client_names=names,topology=sample,enabled=fs.access(CFG.."enabled") or false,
        recovery=fs.access(CFG.."journal") and not fs.access(CFG.."enabled") or false,
        policy=fs.readfile(CFG.."policy") or "priority 0 -\n",proto=proto or "KEEP",apn=name or ""})
end
function action()
    local cmd=http.formvalue("op")
    local settings=cmd=="dns" or cmd=="lan4" or cmd=="fallback6"
    local allowed={enable=true,disable=true,probe=true,save=true,apn=true,validate=true}
    if not settings and not allowed[cmd] then return respond({ok=false,message="操作无效"}) end
    if cmd=="probe" then
        os.execute("("..LIB.."control probe) </dev/null >/dev/null 2>&1 &")
        return respond({ok=true})
    end
    local payload=http.formvalue("data") or ""
    if #payload>100000 or payload:find("%z") then return respond({ok=false,message="输入过长或格式无效"}) end
    local command=LIB.."control "..cmd
    if cmd=="enable" then
        command=LIB.."control queue-enable "..(http.formvalue("prepare_usb")=="1" and "confirmed" or "no")
    end
    if cmd=="save" and http.formvalue("base") then
        local base=http.formvalue("base")
        if #base>100000 or base:find("[%z']") then return respond({ok=false,message="原规则格式无效"}) end
        local digest=util.exec("printf '%s' '"..base.."' | sha256sum"):match("^([0-9a-f]+)")
        if not digest or #digest~=64 then return respond({ok=false,message="无法核对原规则"}) end
        command=command.." "..digest
    end
    if cmd=="validate" then command=LIB.."npdu check -" end
    if cmd=="save" or cmd=="apn" or cmd=="validate" or settings then
        if payload:find("'",1,true) then return respond({ok=false,message="规则和 APN 中不支持单引号"}) end
        command="printf '%s' '"..payload.."' | "..command
    end
    local result=util.exec("("..command..") 2>&1; printf '\\nSTATUS=%d' $?")
    local message,code=result:match("^(.*)\nSTATUS=(%d+)%s*$")
    respond({ok=code=="0",message=code~="0" and (message or "操作失败"):sub(-600) or ""})
end
