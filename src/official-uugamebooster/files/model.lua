local m = Map("uuplugin", translate("网易 UU 游戏加速器"),
	translate("开启后，在同一局域网打开 UU 主机加速 App，绑定路由器并选择游戏设备。"))
m:section(SimpleSection).template = "uuplugin/uuplugin_status"
local s = m:section(NamedSection, "uuplugin", "uuplugin")
s.addremove = false
local enabled = s:option(Flag, "enabled", translate("启用 UU"))
enabled.rmempty = false
function m.on_after_commit()
	luci.sys.call("/etc/init.d/uuplugin restart >/dev/null 2>&1")
end
m:section(SimpleSection).template = "uuplugin/uuplugin_qcode"
return m
