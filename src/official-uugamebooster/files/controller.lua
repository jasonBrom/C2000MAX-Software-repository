module("luci.controller.nradio_adv.uuplugin", package.seeall)
local fs = require "nixio.fs"
local http = require "luci.http"
local sys = require "luci.sys"
local dsp = require "luci.dispatcher"
local platforms = {["openwrt-aarch64"]="OpenWrt ARM64", ["h3c-nx30pro"]="H3C NX30 Pro"}

function index()
	local page = entry({"nradioadv","network","uuplugin"}, call("settings"), "网易 UU 游戏加速器", 98, true)
	page.show, page.icon = true, "gamepad"
	entry({"nradioadv","network","uuplugin","status"}, call("status"), nil, nil, true).leaf = true
	modifier(function()
		local advanced = node("nradio","advanced")
		local target = advanced.target
		if target and (target.view == "nradio_adv/index" or target.view == "nrdual-advanced") then
			advanced.target = template("uuplugin/advanced")
		end
	end, 100)
end

local function runtime(enabled)
	local detail = (fs.readfile("/tmp/uuplugin.state") or ""):gsub("%s+$","")
	if not enabled then return {phase="已停用", detail=detail} end
	if sys.call("/usr/libexec/uuplugin-launcher --core-running") ~= 0 then
		return {phase="正在准备", detail=detail}
	end
	local activation = fs.readfile("/tmp/uu/activate_status") or ""
	local active = tonumber(activation:match('uu_status[%s"\047]*[=:][%s"\047]*(%d+)') or activation:match("^%s*(%d+)%s*$")) or 0
	local core = (fs.readfile("/tmp/uu/.official-source") or ""):match("type=([%w%-]+)")
	local version = (fs.readfile("/tmp/uu/uu.conf") or ""):match("version=(v[%w%.%-]+)")
	return {phase=active > 0 and "App 已激活" or "核心已启动，等待 App 绑定或下发配置",
		core=table.concat({platforms[core] or "",version or ""}," "), detail=""}
end

function status()
	local uci = require("luci.model.uci").cursor()
	http.header("Cache-Control","no-store")
	http.prepare_content("application/json")
	http.write_json(runtime(uci:get("uuplugin","uuplugin","enabled") == "1"))
end

function settings()
	local uci = require("luci.model.uci").cursor()
	local section = "uuplugin"
	local enabled = uci:get(section,section,"enabled") == "1"
	local platform = uci:get(section,section,"platform") or "openwrt-aarch64"
	local message
	if http.getenv("REQUEST_METHOD") == "POST" then
		if not dsp.test_post_security() then return end
		local selected = http.formvalue("platform") or platform
		local flag = http.formvalue("cbid.uuplugin.uuplugin.enabled")
		if http.formvalue("cbi.cbe.uuplugin.uuplugin.enabled") ~= "1" or
		   (flag and flag ~= "1") or not platforms[selected] then
			http.status(400, "Bad Request")
			message = "设置无效，请重新选择。"
		elseif enabled ~= (flag == "1") or platform ~= selected then
			if uci:set(section,section,"enabled",flag or "0") and
			   uci:set(section,section,"platform",selected) and uci:commit(section) then
				enabled, platform = flag == "1", selected
				if sys.call("/etc/init.d/uuplugin restart >/dev/null 2>&1") == 0 then
					message = "设置已应用"
				else
					http.status(500, "Service restart failed")
					message = "设置已保存，服务重启失败，请查看系统日志。"
				end
			else
				uci:revert(section)
				http.status(500, "Commit failed")
				message = "保存失败，请重试。"
			end
		else
			message = "设置已应用"
		end
	end
	http.header("Cache-Control", "no-store")
	require("luci.template").render("uuplugin/settings", {
		enabled=enabled, platform=platform, state=runtime(enabled), message=message
	})
end
