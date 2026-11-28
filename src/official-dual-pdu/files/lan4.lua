local M = {}
local marker = 'nrdual_lan4'
local modes = {'ra', 'dhcpv6', 'ndp'}

function M.enabled(c)
    return c:get('dhcp',marker,'enabled') == '1'
end

-- Commit the saved advertisement settings and the switch in the same UCI file.
function M.configure(c, network, enable)
    local kind = c:get('dhcp',marker)
    assert(not kind or kind == 'nrdual_compat', '局域网兼容配置段名称冲突')
    if M.enabled(c) == enable then return false end
    local sections = {}
    c:foreach('dhcp','dhcp',function(s)
        if (enable and s.interface == network) or (not enable and s.nrdual_saved == '1') then
            sections[#sections+1] = s
        end
    end)
    assert(not enable or #sections>0, "找不到局域网 DHCP 配置")
    for _,s in ipairs(sections) do
        local id = s['.name']
        for _,key in ipairs(modes) do
            local saved = 'nrdual_prev_'..key
            if enable then
                if s[key] then assert(c:set('dhcp',id,saved,s[key])) end
                assert(c:set('dhcp',id,key,'disabled'))
            else
                if s[key] == 'disabled' then
                    if s[saved] then assert(c:set('dhcp',id,key,s[saved]))
                    else assert(c:delete('dhcp',id,key)) end
                end
                if s[saved] then assert(c:delete('dhcp',id,saved)) end
            end
        end
        if enable then assert(c:set('dhcp',id,'nrdual_saved','1'))
        else assert(c:delete('dhcp',id,'nrdual_saved')) end
    end
    if enable then
        assert(c:set('dhcp',marker,'nrdual_compat'))
        assert(c:set('dhcp',marker,'enabled','1'))
    else assert(c:delete('dhcp',marker)) end
    assert(c:commit('dhcp'),'无法保存局域网 IPv6 设置')
    return true
end

return M
