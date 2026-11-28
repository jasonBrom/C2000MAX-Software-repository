local lib='/usr/lib/nradio-pdu/'
local dns=dofile(lib..'dns.lua')
local lan4=dofile(lib..'lan4.lua')
local uci=require('uci')
local c=uci.cursor()
local include='nrdual_compat'

local function run(command) return os.execute(command..' >/dev/null')==0 end
local function clean(config)
    assert(not next(uci.cursor():changes(config) or {}),'请先保存或撤销原厂 '..config..' 的待应用修改')
end
local function dns_reload()
    return run('/etc/init.d/dnsmasq restart') and run('i=0; until pidof dnsmasq >/dev/null; do i=$((i+1)); [ "$i" -lt 5 ] || exit 1; sleep 1; done')
end
local function check_include()
    if not c:get('firewall',include) then return end
    assert(c:get('firewall',include)=='include' and c:get('firewall',include,'path')==lib..'lan-filter','防火墙配置名称冲突')
end
local function sync_filter()
    local enabled=lan4.enabled(c)
    local installed=c:get('firewall',include)
    check_include()
    if enabled and not installed then
        assert(c:set('firewall',include,'include'))
        assert(c:set('firewall',include,'path',lib..'lan-filter'))
        assert(c:set('firewall',include,'reload','1'))
        assert(c:commit('firewall'))
    end
    assert(run(lib..'lan-filter'),'局域网 IPv6 过滤规则应用失败')
    if not enabled and installed then
        assert(c:delete('firewall',include))
        assert(c:commit('firewall'))
    end
end
local function compatibility(enable)
    clean('dhcp'); clean('firewall'); check_include()
    local old=lan4.enabled(c)
    if enable and not old and run('ip6tables -S NRDUAL_LAN4 2>/dev/null') then
        error('局域网 IPv6 过滤链名称冲突')
    end
    lan4.configure(c,'lan',enable)
    local ok,err=pcall(function()
        sync_filter()
        if old~=enable then assert(run('/etc/init.d/odhcpd reload'),'IPv6 通告服务刷新失败') end
    end)
    if not ok then
        lan4.configure(c,'lan',old); sync_filter()
        assert(run('/etc/init.d/odhcpd reload'),'原 IPv6 通告设置恢复失败')
        error(err)
    end
    if enable and not old then
        -- Existing hardware-forwarded sessions may bypass FORWARD. Evict only
        -- IPv6 flows for LAN neighbors on this one explicit mode transition.
        local lines=io.popen('ip -6 neigh show dev br-lan')
        for line in lines:lines() do
            local addr=line:match('^([%x:]+)%s+')
            if addr and line:find('lladdr',1,true) and not addr:match('^fe[89ab]') then
                run('conntrack -D -f ipv6 -s '..addr..' 2>/dev/null')
                run('conntrack -D -f ipv6 -d '..addr..' 2>/dev/null')
            end
        end
        lines:close()
    end
end
local function main(op)
    if op=='dns' then
        clean('dhcp')
        local mode=io.read('*l')
        local addresses=io.read('*l') or ''
        dns.apply(c,mode,addresses,dns_reload)
    elseif op=='lan4' then
        local value=io.read('*l')
        assert(value=='1' or value=='0','兼容模式选项无效')
        compatibility(value=='1')
    elseif op=='sync-lan4' then
        clean('firewall'); sync_filter()
    elseif op=='remove-settings' then
        if lan4.enabled(c) or c:get('firewall',include) then compatibility(false) end
        local managed=false
        c:foreach('dhcp','dnsmasq',function(s) if s.nrdual_dns_before then managed=true end end)
        if managed then clean('dhcp'); dns.remove(c,dns_reload) end
    else error('未知网络设置') end
end
local ok,err=pcall(main,arg[1])
if not ok then io.stderr:write(tostring(err),'\n'); os.exit(1) end
