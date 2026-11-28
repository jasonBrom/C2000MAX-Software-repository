-- Track rules installed by the UU core in the stock legacy firewall.
local json = require "luci.jsonc"
local fs = require "nixio.fs"
local nixio = require "nixio"
local path = "/tmp/uu/.stock-rules"
local raw = fs.readfile(path)
local rules = raw and assert(json.parse(raw), "invalid UU rule journal") or {}
local function save()
	assert(fs.writefile(path .. ".new", json.stringify(rules)))
	assert(fs.rename(path .. ".new", path))
end
local function run(tool, args, quiet)
	assert(tool == "iptables" or tool == "ip6tables")
	local pid = assert(nixio.fork())
	if pid == 0 then
		if quiet then
			local null = assert(nixio.open("/dev/null","w"))
			nixio.dup(null, nixio.stdout)
			nixio.dup(null, nixio.stderr)
		end
		nixio.exec("/usr/sbin/" .. tool .. "-legacy", unpack(args))
		os.exit(127)
	end
	local _, how, code = nixio.waitpid(pid)
	return how == "exited" and code or 127
end
local function command(tableName, op, chain, spec)
	local a = {"-w", "-t", tableName, op, chain}
	for _, x in ipairs(spec or {}) do a[#a+1] = x end
	return a
end
local function remove(row)
	local chain = row[4]
	local isChain = row[3] == "-X"
	local check = run(row[1], command(row[2], isChain and "-S" or "-C", chain, row[5]), true)
	if check == 1 then return true end
	return check == 0 and run(row[1], command(row[2], row[3], chain, row[5]), true) == 0
end
if arg[1] == "--forwarding-status" then
	for _, row in ipairs(rules) do
		if row[3] == "-D" and (row[2] == "mangle" or row[2] == "nat") then
			local spec = row[5] or {}
			for i, value in ipairs(spec) do
				local target = spec[i+1]
				if (value == "-j" or value == "--jump") and
				   (target == "TPROXY" or target == "REDIRECT" or target == "DNAT") and
				   run(row[1], {"-t", row[2], "-C", row[4], unpack(spec)}, true) == 0 then
					os.exit(0)
				end
			end
		end
	end
	os.exit(1)
end
if arg[1] == "cleanup" then
	for n = #rules, 1, -1 do
		if remove(rules[n]) then table.remove(rules, n); save() end
	end
	os.exit(#rules == 0 and 0 or 1)
end
local tool = table.remove(arg, 1)
local tbl, op, pos = "filter", nil, nil
local actions = {["-A"]=1,["-I"]=1,["-N"]=1,["-D"]=1,["-X"]=1,["-F"]=1}
for i, v in ipairs(arg) do
	if v == "-h" or v == "--help" or v == "-V" or v == "--version" then os.exit(run(tool, arg)) end
	if v == "-t" then tbl = arg[i+1] end
	if actions[v] then op, pos = v, i; break end
end
if not op then
	for _, v in ipairs(arg) do
		if v == "-C" or v == "-L" or v == "-S" then os.exit(run(tool, arg)) end
	end
	os.exit(2)
end
local chain = arg[pos+1]
if not chain then os.exit(2) end
local spec = {}
local first = pos + 2
if op == "-I" and tonumber(arg[first]) then first = first + 1 end
for i = first, #arg do spec[#spec+1] = arg[i] end
local isChain = op == "-X" or op == "-N" or op == "-F"
local row = {tool, tbl, isChain and "-X" or "-D", chain, spec}
local match
for i, item in ipairs(rules) do
	if json.stringify(item) == json.stringify(row) then match = i; break end
end
if op == "-F" then
	if not match then os.exit(1) end
	os.exit(run(tool, arg))
end
if op == "-D" or op == "-X" then
	if not match then os.exit(1) end
	if not remove(row) then os.exit(1) end
	table.remove(rules, match); save(); os.exit(0)
end
local exists = run(tool, command(tbl, isChain and "-S" or "-C", chain, spec), true)
if exists == 0 then os.exit(isChain and not match and 1 or 0) end
-- Legacy "-S missing-chain" can return 1; reject syntax/permission failures.
if exists ~= 1 then os.exit(exists) end
if not match then rules[#rules+1] = row; save() end
os.exit(run(tool, arg))
