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

-- Both NetEase cores may apply a tunnel without publishing activate_status.
-- Read the current process and network state on each poll so stopping a game is visible too.
local function core_pid()
	local function owns(pid)
		if not pid or not pid:match("^%d+$") then return false end
		local exe = fs.readlink("/proc/" .. pid .. "/exe")
		return exe == "/tmp/uu/uuplugin" or exe == "/tmp/uu/uuplugin (deleted)"
	end
	local pid = (fs.readfile("/var/run/uuplugin.pid") or ""):match("^%s*(%d+)%s*$")
	if owns(pid) then return pid end
	for id in fs.dir("/proc") do
		if owns(id) then return id end
	end
end

local function tunnel_up(name)
	if not name or #name > 15 or not name:match("^[%w_%.%-]+$") then return false end
	local net = "/sys/class/net/" .. name
	local flags = tonumber(fs.readfile(net .. "/flags") or "")
	return flags and flags % 2 == 1 and fs.access(net .. "/tun_flags")
end

local function core_tunnel(pid)
	local dir = "/proc/" .. pid .. "/fdinfo"
	local descriptors = fs.dir(dir)
	if descriptors then
		for fd in descriptors do
			-- Only TUN file descriptors expose the kernel's "iff" field.
			local path = "/proc/" .. pid .. "/fd/" .. fd
			if fs.readlink(path) == "/dev/net/tun" then
				local info = fs.readfile(dir .. "/" .. fd) or ""
				local name = ("\n" .. info):match("\niff:%s*([%w_%.%-]+)")
				if tunnel_up(name) then return name end
			end
		end
	end
end

local function runtime(enabled)
	local detail = (fs.readfile("/tmp/uuplugin.state") or ""):gsub("%s+$","")
	if not enabled then return {phase="已停用", detail=detail} end
	local pid = core_pid()
	if not pid then return {phase="正在准备", detail=detail} end
	local core = (fs.readfile("/tmp/uu/.official-source") or ""):match("type=([%w%-]+)")
	local version = (fs.readfile("/tmp/uu/uu.conf") or ""):match("version=(v[%w%.%-]+)")
	local state = {core=table.concat({platforms[core] or "",version or ""}," "), detail=""}
	local config = {}
	for line in (fs.readfile("/tmp/uu/uu_stack_config") or ""):gmatch("[^\r\n]+") do
		local k,v = line:gsub("^%s*export%s+", ""):match("^%s*(UU_[%u_]+)%s*=%s*(.-)%s*$")
		if k then config[k] = v:gsub("^[\"']", ""):gsub("[\"']$", "") end
	end
	local tun = core_tunnel(pid)
	local named = config.UU_TUN_NAME
	if not tun and tunnel_up(named) then
		local baseline = fs.readfile("/tmp/uu/.netdev-before")
		if baseline and not ("\n"..baseline.."\n"):find("\n"..named.."\n", 1, true) then tun = named end
	end
	local activation = (fs.readfile("/tmp/uu/activate_status") or ""):lower()
	local active = tonumber(activation:match("^%s*(%d+)%s*$") or activation:match([=[%f[%w_]uu_status[%s"']*[=:][%s"']*(%d+)]=]))
	if tun then
		state.phase, state.detail = "加速隧道已启用", "当前隧道 · " .. tun
	elseif (fs.stat("/tmp/uu/.stock-rules", "size") or 0) > 2 and
	       sys.call("/usr/libexec/uu-stock/xt-rule --forwarding-status >/dev/null 2>&1") == 0 then
		state.phase, state.detail = "已安装加速规则", "已在原厂防火墙中找到 UU 下发的转发规则。"
	elseif (named and named ~= "") or tonumber(config.UU_ROUTE_FWMARK_TABLE) or
	       tonumber(config.UU_ROUTE_DEFAULT_TABLE) or tonumber(config.UU_DEVICE_FWMARK) or
	       (config.UU_DEVICE_IP and config.UU_DEVICE_IP:match("^%d+%.%d+%.%d+%.%d+$")) then
		state.phase, state.detail = "已收到加速配置", "当前未检测到已启用的 UU 隧道。"
	elseif active and active > 0 then
		state.phase = "App 已激活"
	else
		state.phase, state.detail = "核心已启动", "可在 UU App 查看设备的加速状态。"
	end
	return state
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
