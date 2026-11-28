module("luci.controller.nradio_adv.uuplugin", package.seeall)
function index()
	local page = entry({"nradioadv","network","uuplugin"}, cbi("uuplugin"), "网易 UU 游戏加速器", 98, true)
	page.show = true
	page.icon = "nradio-dividing"
	entry({"nradioadv","network","uuplugin","status"}, call("status"), nil, nil, true).leaf = true
end

function status()
	local fs = require "nixio.fs"
	local sys = require "luci.sys"
	local uci = require("luci.model.uci").cursor()
	local http = require "luci.http"
	local running = sys.call("/usr/libexec/uuplugin-launcher --core-running") == 0
	local status = fs.readfile("/tmp/uu/activate_status") or ""
	local activated = tonumber(status:match('uu_status[%s"\047]*[=:][%s"\047]*(%d+)') or status:match("^%s*(%d+)%s*$")) or 0
	local phase = "已停用"
	if uci:get("uuplugin","uuplugin","enabled") == "1" then
		phase = running and (activated > 0 and "App 已激活" or "核心已启动，等待 App 绑定或下发配置") or "正在准备"
	end
	http.prepare_content("application/json")
	http.write_json({phase=phase, detail=(fs.readfile("/tmp/uuplugin.state") or ""):gsub("%s+$","")})
end
