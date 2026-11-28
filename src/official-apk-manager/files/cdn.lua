local fs = require "nixio.fs"
local M = {}
M.providers = {
    {id="edgeone", name="EdgeOne", domain="o-gcdn1.w8.hk", logo="edgeone.png"},
    {id="cloudflare", name="Cloudflare (jsDelivr)", domain="testingcf.jsdelivr.net", logo="cloudflare.png"},
    {id="direct", name="直连", domain="raw.githubusercontent.com"}
}
M.catalog = "jasonBrom/C2000MAX-Software-repository/main/catalog/store-v1.apk"
M.setting = "/etc/nradio-apk-manager/provider"
M.clash_prefix = "http://127.0.0.1/cgi-bin/nr-edgeone?"
function M.provider(id)
    for _,p in ipairs(M.providers) do if p.id==id then return p end end
end
function M.selected()
    return M.provider((fs.readfile(M.setting) or ""):match("^(%w+)")) or M.providers[1]
end
function M.url(p, path)
    if type(path)~="string" or path:find("[^%w_+./~-]") or path:find("..",1,true) or path:find("//",1,true) then return nil end
    local owner,repo,ref,file = path:match("^([%w_.-]+)/([%w_.-]+)/([%w_.-]+)/(.+)$")
    if not owner then return nil end
    if p.id=="cloudflare" then return "https://"..p.domain.."/gh/"..owner.."/"..repo.."@"..ref.."/"..file end
    return "https://"..p.domain.."/"..path
end
return M
