local ip = require('luci.ip')
local M = {}
local auto_file = '/tmp/resolv.conf.d/resolv.conf.auto'
local presets = {
    ali = {'223.5.5.5', '223.6.6.6'}, tencent = {'119.29.29.29'},
    dns114 = {'114.114.114.114'}, baidu = {'180.76.76.76'}, cloudflare = {'1.1.1.1', '1.0.0.1'}
}

local function list(v)
    if type(v) == 'table' then return v end
    return v and {v} or {}
end

local function instance(c)
    local active = {}
    c:foreach('dhcp', 'dnsmasq', function(s)
        if s.disabled ~= '1' and s.port ~= '0' then active[#active+1] = s end
    end)
    if #active ~= 1 then return nil, '请在 DHCP/DNS 页面管理当前 DNS 实例' end
    return active[1]
end

local function numeric(s)
    if type(s) ~= 'string' or #s > 45 or not s:match('^[%x:.]+$') then return nil end
    local a = ip.new(s)
    if not a or not (a:is4() or a:is6()) then return nil end
    local address = a:string()
    if address == '::' or address == '::1' or address == '0.0.0.0' or address == '255.255.255.255'
        or address:match('^127%.') or address:match('^::ffff:') or address:match('^ff%x%x:')
        or address:match('^fe[89ab]%x:') then return nil end
    if a:is4() and tonumber(address:match('^(%d+)')) >= 224 then return nil end
    return address
end

function M.validate(mode, text)
    if mode == 'auto' then return {} end
    if presets[mode] then return presets[mode] end
    assert(mode == 'custom', '未知 DNS 选项')
    assert(type(text) == 'string' and #text <= 512, '请输入 DNS 服务器 IP 地址')
    local addresses, seen = {}, {}
    for s in text:gmatch('[^,%s]+') do
        local a = assert(numeric(s), 'DNS 地址无效：'..s)
        if not seen[a] then addresses[#addresses+1] = a; seen[a] = true end
    end
    assert(#addresses >= 1 and #addresses <= 6, '请输入 1 至 6 个 DNS 地址')
    return addresses
end

local function parts(s)
    local scoped, defaults = {}, {}
    for _,v in ipairs(list(s.server)) do
        if v:sub(1,1) == '/' and not v:match('^/#/') then scoped[#scoped+1] = v
        else defaults[#defaults+1] = v end
    end
    return scoped, defaults
end

local function mode_of(s, defaults)
    if s.noresolv ~= '1' then
        if #defaults == 0 and (not s.resolvfile or s.resolvfile == auto_file) then return 'auto' end
        return 'system'
    end
    if #defaults == 0 then return 'system' end
    for _,v in ipairs(defaults) do if not numeric(v) then return 'system' end end
    if s.nrdual_dns_profile ~= 'custom' then
        for k,vals in pairs(presets) do
            if table.concat(vals,' ') == table.concat(defaults,' ') then return k end
        end
    end
    return 'custom'
end

function M.status(c, readfile)
    local s,reason = instance(c)
    if not s or s.serversfile then return {mode='system',locked=true,note=reason or '上游由 serversfile 管理'} end
    local _,defaults = parts(s)
    local mode = mode_of(s, defaults)
    local upstream = defaults
    if mode == 'auto' then
        upstream = {}
        local seen = {}
        for addr in (readfile(auto_file) or ''):gmatch('nameserver%s+(%S+)') do
            if not seen[addr] then upstream[#upstream+1] = addr; seen[addr] = true end
        end
    end
    return {mode=mode, upstream=upstream}
end

local function write(c,id,k,v)
    if v ~= nil then assert(c:set('dhcp',id,k,v), '无法保存 DNS 设置')
    elseif c:get('dhcp',id,k) ~= nil then assert(c:delete('dhcp',id,k), '无法更新 DNS 设置') end
end

function M.apply(c,mode,text,reload)
    local servers = M.validate(mode,text)
    local s,reason = instance(c)
    assert(s,reason)
    assert(not s.serversfile,'上游由 serversfile 管理')
    local scoped,defaults = parts(s)
    if mode_of(s,defaults) == mode and (mode ~= 'custom' or table.concat(servers,' ') == table.concat(defaults,' ')) then
        return false
    end
    local id = s['.name']
    -- Record only the options we own, alongside the dnsmasq edit in the same commit.
    local json = require('luci.jsonc')
    local function snapshot(row)
        return json.stringify({server=row.server, noresolv=row.noresolv, resolvfile=row.resolvfile})
    end
    if not s.nrdual_dns_before then write(c,id,'nrdual_dns_before',snapshot(s)) end
    for _,v in ipairs(servers) do scoped[#scoped+1] = v end
    write(c,id,'server',#scoped > 0 and scoped or nil)
    write(c,id,'noresolv',mode ~= 'auto' and '1' or nil)
    if mode == 'auto' then write(c,id,'resolvfile',auto_file) end
    write(c,id,'nrdual_dns_profile',mode)
    write(c,id,'nrdual_dns_after',snapshot(c:get_all('dhcp',id)))
    assert(c:commit('dhcp'),'无法提交 DNS 设置')
    if reload and not reload() then
        for _,k in ipairs({'server','noresolv','resolvfile','nrdual_dns_profile','nrdual_dns_before','nrdual_dns_after'}) do write(c,id,k,s[k]) end
        assert(c:commit('dhcp'),'恢复 DNS 配置失败')
        if not reload() then error('已恢复原配置，DNS 服务重新加载失败',0) end
        error('DNS 服务重新加载失败，已恢复原配置',0)
    end
    return true
end

function M.remove(c,reload)
    local json = require('luci.jsonc')
    local changed = {}
    c:foreach('dhcp','dnsmasq',function(s)
        if not s.nrdual_dns_before then return end
        local id = s['.name']
        local original = assert(json.parse(s.nrdual_dns_before))
        local applied = assert(json.parse(s.nrdual_dns_after))
        -- A later manual change to upstream selection takes precedence.
        local scoped,current = parts(s)
        local _,expected = parts(applied)
        if table.concat(current,' ') == table.concat(expected,' ') and s.noresolv == applied.noresolv and s.resolvfile == applied.resolvfile then
            local _,old = parts(original)
            for _,v in ipairs(old) do scoped[#scoped+1]=v end
            write(c,id,'server',#scoped>0 and scoped or nil)
            write(c,id,'noresolv',original.noresolv)
            write(c,id,'resolvfile',original.resolvfile)
        end
        for _,k in ipairs({'nrdual_dns_profile','nrdual_dns_before','nrdual_dns_after'}) do write(c,id,k,nil) end
        changed[#changed+1] = s
    end)
    if #changed==0 then return end
    assert(c:commit('dhcp'))
    if not reload() then
        for _,s in ipairs(changed) do
            for _,key in ipairs({'server','noresolv','resolvfile','nrdual_dns_profile','nrdual_dns_before','nrdual_dns_after'}) do
                write(c,s['.name'],key,s[key])
            end
        end
        assert(c:commit('dhcp'))
        reload()
        error('DNS 服务刷新失败，已保留配置，可重试卸载',0)
    end
end
return M
