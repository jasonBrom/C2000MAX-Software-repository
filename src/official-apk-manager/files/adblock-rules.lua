local m=Map("adblock-fast","AdBlock Fast · 过滤规则")
local main=m:section(NamedSection,"config","adblock-fast","域名例外与拦截")
main.addremove=false
local allow=main:option(DynamicList,"allowed_domain","允许的域名")
allow.datatype="hostname"
local block=main:option(DynamicList,"blocked_domain","拦截的域名")
block.datatype="hostname"
local sources=m:section(TypedSection,"file_url","订阅规则")
sources.anonymous=true
sources.addremove=false
sources.template="cbi/tblsection"
sources:option(DummyValue,"name","名称")
local enabled=sources:option(Flag,"enabled","启用")
enabled.rmempty=false
enabled.default="1"
return m
