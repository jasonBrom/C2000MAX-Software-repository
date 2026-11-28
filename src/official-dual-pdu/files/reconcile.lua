-- Replay the installed NPDU_PICK chains on the original tuple before expiring an
-- existing NAT mapping. Only the chains emitted by the local rule compiler apply.
local ip = require "luci.ip"
local networks, protocols = {}, { tcp=6, udp=17, icmp=1, ["ipv6-icmp"]=58 }
local neighbors, sets = {}, {}
local neighbors_pipe = assert(io.popen("ip neigh show dev br-lan"))
for line in neighbors_pipe:lines() do
    local addr, mac = line:match("^(%S+)%s+lladdr%s+([%x:]+)")
    if addr then neighbors[addr] = mac:lower() end
end
neighbors_pipe:close()

local function member(set, addr)
    if not sets[set] then
        sets[set] = {}
        -- Domain sets are small exact-address sets. Country and ASN sets are
        -- large prefix tables: let the kernel do those lookups on demand.
        if set:match("_" .. string.rep("%x",16) .. "$") then
            local p = assert(io.popen("ipset save " .. set))
            assert((p:read("*l") or ""):match("^create "), "missing address set " .. set)
            for line in p:lines() do
                local value = line:match("^add %S+ (%S+)")
                if value then sets[set][value] = true end
            end
            p:close()
            sets[set].complete = true
        end
    end
    local cache = sets[set]
    if not cache.complete and cache[addr] == nil then
        local rc = os.execute("ipset -q test " .. set .. " " .. addr)
        assert(rc == 0 or rc == 256, "ipset lookup failed")
        cache[addr] = rc == 0
    end
    return cache[addr] == true
end

local function load_chains(family)
    local chains = {}
    for line in io.lines("/tmp/nradio-pdu/mangle" .. family) do
        local name, body = line:match("^%-A (NPDU_%S+) (.*)")
        if name == "NPDU_PICK" or (name and name:match("^NPDU_X%d+_%d+$")) then
            local t = {}
            for token in body:gmatch("%S+") do t[#t+1] = token end
            local r = {jump=t[#t-1], target=t[#t]}
            assert(r.jump == "-j" or r.jump == "-g")
            local i = 1
            while i < #t-1 do
                local op, val = t[i], t[i+1]
                if op == "-m" or op == "--comment" then i=i+2
                elseif op == "!" then r.negative=true; i=i+1
                elseif op == "--mark" then
                    -- A successful simulated pick returns its verdict immediately.
                    assert(r.negative and val:match("^0/")); r.mark_guard=true; i=i+2
                elseif op == "--match-set" then
                    assert(val:match("^npdu[46]_[%w]+$") and t[i+2]=="dst")
                    r.set=val; i=i+3
                elseif op == "--mac-source" then r.mac=val:lower(); i=i+2
                elseif op == "-p" then r.proto=assert(protocols[val]); i=i+2
                elseif op == "-d" then
                    networks[val]=networks[val] or assert(ip.new(val))
                    r.net=networks[val]; i=i+2
                elseif op == "--dport" or op == "--dports" then
                    r.ports={}
                    for item in val:gmatch("[^,]+") do
                        local lo,hi=item:match("^(%d+):(%d+)$")
                        r.ports[#r.ports+1]={assert(tonumber(lo or item)),assert(tonumber(hi or item))}
                    end
                    i=i+2
                else error("Unsupported NPDU rule: "..line) end
            end
            chains[name]=chains[name] or {}
            table.insert(chains[name],r)
        end
    end
    assert(chains.NPDU_PICK, "missing policy chain")
    return chains
end

local chains = {[4]=load_chains(4), [6]=load_chains(6)}
local function port_matches(ports, port)
    for _,range in ipairs(ports) do if port>=range[1] and port<=range[2] then return true end end
    return false
end

return function(family, src, dst, proto, port, current, sport, established)
    local graph=chains[family]
    local function walk(name)
        if name=="NPDU_ONE" then return 1 end
        if name=="NPDU_TWO" then return 2 end
        for _,r in ipairs(assert(graph[name])) do
            if not r.mark_guard and (not r.proto or r.proto==proto)
                and (not r.ports or port_matches(r.ports,port))
                and (not r.net or r.net:contains(dst))
                and (not r.set or member(r.set,dst) ~= (r.negative==true)) then
                if r.mac and not neighbors[src] then return 0 end  -- cannot classify this client
                if not r.mac or neighbors[src]==r.mac then
                    if r.target=="RETURN" then return nil end
                    local verdict=walk(r.target)
                    if verdict~=nil or r.jump=="-g" then return verdict end
                end
            end
        end
    end
    local verdict=walk("NPDU_PICK") or 0
    if verdict~=0 and verdict~=current and proto==6 and established then
        local cmd=("ipset -exist add npdu_reconnect%d %s,tcp:%d,%s"):format(family,src,sport,dst)
        assert(os.execute(cmd)==0,"could not retire old TCP socket")
    end
    return verdict
end
