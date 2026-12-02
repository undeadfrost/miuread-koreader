
package.path="./miuread.koplugin/?.lua;"..package.path
package.loaded["libs/libkoreader-lfs"]={}
local U=require("miuread.util")

local file=assert(io.open("miuread.koplugin/main.lua","rb"))
local main=file:read("*a")
file:close()
local function load_methods(first,last,env)
    local start=assert(main:find(first,1,true))
    local stop=assert(main:find(last,start+#first,true))
    env.Plugin={}
    setmetatable(env,{__index=_G})
    setfenv(assert(loadstring(main:sub(start,stop-1))),env)()
    return env.Plugin
end

-- A book with stale EPUB shelf metadata can be identified as PDF by E-Ink.
local reading=load_methods("function Plugin:_open_eink_book_online", "function Plugin:chapter_menu",{U=U})
local book={bookId="pdf-book",format="epub",bookInfo={format="epub"}}
local catalog_calls,download_calls=0,0
local reader=setmetatable({
    store={variant=function() return nil end,auth=function() return {} end},
    require_login=function() return true end,
    _whole_offline_record=function() return nil end,
    _request_catalog=function(_,requested,_,ready)
        catalog_calls=catalog_calls+1
        assert(requested==book and catalog_calls==1)
        return ready({},nil,nil,nil,true)
    end,
    download=function(_,requested,options)
        assert(requested.bookId==book.bookId)
        assert(require("miuread.eink_pdf").is_book(requested))
        assert(options.read_online and not options.chapter_uid)
        download_calls=download_calls+1
        return true
    end,
},{__index=reading})
assert(reader:_open_eink_book_online(book))
assert(book.bookInfo.format=="epub" and catalog_calls==1 and download_calls==1)

-- An association with a Wi-Fi access point is insufficient while the backend
-- explicitly reports offline. A cancelled poll must not invoke a stale callback.
local state,now={connected=true,online=false,network_phase="connected"},0
local scheduled={}
local function tick(time)
    now=time
    assert(table.remove(scheduled,1))()
end
local network=load_methods("function Plugin:_wait_for_network","function Plugin:list(",{
    os={time=function() return now end},
    HomeData={quick_device_state=function() return state end},
    UIManager={scheduleIn=function(_,_,fn) scheduled[#scheduled+1]=fn end},
})
local listening=setmetatable({_network_radio_hint=function() return true end},{__index=network})
listening:_wait_for_network("resume",function() error("cancelled poll ran") end,{require_online=true})
listening:_cancel_network_waits()
local calls=0
listening:_wait_for_network("resume",function(ready) assert(ready); calls=calls+1 end,{require_online=true})
tick(5)
tick(6)
assert(calls==0 and #scheduled==1)
state.online=true
tick(8)
assert(calls==1 and #scheduled==0)
state.online=nil
listening:_wait_for_network("resume",function(ready) assert(ready); calls=calls+1 end,{require_online=true})
tick(10)
assert(calls==2)

-- OTA uses the shared transfer with release identity and stable route keys.
local Digests=require("miuread.digests")
local Updater=require("miuread.updater")
local sha=string.rep("a",64)
local keep
package.loaded["miuread.extension_download"]={
    run=function(_,dir,spec)
        assert(dir=="updates/transfer-"..sha and spec.sha256==sha)
        assert(spec.prefer_curl and spec.size==6*1024*1024)
        assert(#spec.sources>1 and spec.sources[1].preferred)
        assert(spec.sources[1].key==Digests.sha256(spec.url):sub(1,20))
        return {ok=true,path=dir.."/package.zip",bytes=spec.size,route_key="mirror"}
    end,
    cancel_transport=function(dir) keep=dir end,
}
os.rename=function(from,to)
    assert(from=="updates/transfer-"..sha.."/package.zip")
    assert(to=="updates/miuread-6.8.0.zip")
    return true
end
U.remove_tree=function(dir) assert(dir=="updates/transfer-"..sha) end
local updater=Updater:new(nil,{updates_dir="updates",update_state=function() return {} end})
updater._cleanup_update_artifacts=function() end
local manifest={url="https://github.com/miumiupy98-art/miuread-koreader/releases/download/v6.8.0/miuread.zip",
    version="6.8.0",size=6*1024*1024,sha256=sha}
assert(updater:download(manifest)=="updates/miuread-6.8.0.zip")
updater:cancel_download(manifest)
assert(keep=="updates/transfer-"..sha)
manifest.sha256="abcd"
assert(not pcall(updater.download,updater,manifest))
