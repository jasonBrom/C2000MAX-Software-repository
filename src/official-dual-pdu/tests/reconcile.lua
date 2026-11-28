-- Run on the target with lua tests/reconcile.lua <empty temporary directory>.
-- Exercise the compiler and classifier together without changing live rules.
local scratch=assert(arg[1])
assert(scratch:match("^/tmp/[A-Za-z0-9._-]+$"))
local policy=scratch.."/policy"
local f=assert(io.open(policy,"w"))
f:write([[priority 0 -
device 1 02:00:00:00:00:01
expr 2 (ip in 203.0.113.0/24 OR ip in 2001:db8:23::/64) AND proto eq tcp AND NOT port in 8000-8100
expr 2 domain contains ip.cn
udp 2 53
]])
f:close()
for _,fam in ipairs({4,6}) do
    assert(os.execute("/usr/lib/nradio-pdu/npdu v"..fam.." "..policy.." > "..scratch.."/mangle"..fam)==0)
end
local function stream(text)
    local f=assert(io.tmpfile());f:write(text);f:seek("set");return f
end
local env=setmetatable({io={
    lines=function(path) return io.lines(scratch.."/"..assert(path:match("(mangle[46])$"))) end,
    popen=function(cmd)
        if cmd=="ip neigh show dev br-lan" then
            return stream("192.0.2.1 lladdr 02:00:00:00:00:01 REACHABLE\n192.0.2.2 lladdr 02:00:00:00:00:02 STALE\n2001:db8::2 lladdr 02:00:00:00:00:02 STALE\n")
        end
        local set=assert(cmd:match("^ipset save (npdu[46]_%x+)$"))
        return stream("create "..set.." hash:ip\nadd "..set.." 198.51.100.10 timeout 60\n")
    end
}},{__index=_G})
local classify=setfenv(assert(loadfile("/usr/lib/nradio-pdu/reconcile.lua")),env)()
assert(classify(4,"192.0.2.1","203.0.113.11",6,443)==1)
assert(classify(4,"192.0.2.2","203.0.113.11",6,443)==2)
assert(classify(4,"192.0.2.2","203.0.113.11",6,8050)==1)
assert(classify(4,"192.0.2.2","198.51.100.10",6,443)==2)
assert(classify(4,"192.0.2.2","198.51.100.11",17,53)==2)
assert(classify(4,"192.0.2.2","198.51.100.11",17,443)==1)
assert(classify(6,"2001:db8::2","2001:db8:23::1",6,443)==2)
assert(classify(6,"2001:db8::2","2001:db8:24::1",6,443)==1)
assert(classify(4,"192.0.2.3","203.0.113.11",6,443)==0)
print("PASS: route reconciliation across families, device precedence, ports, domains and unknown neighbors")
