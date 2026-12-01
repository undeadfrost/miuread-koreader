package.path="./miuread.koplugin/?.lua;"..package.path
package.loaded["libs/libkoreader-lfs"]={}
local Reader=require("miuread.reader_excerpt")
local U=require("miuread.util")
local screen={getWidth=function() return 1072 end,getHeight=function() return 1448 end}
local saw_screen=false
local document={getTextFromPositions=function(_,first,last,quiet)
    assert(first.x==3 and last.y==1444 and quiet)
    saw_screen=true
    return {text=" One line.\r\nNext line. "}
end}
assert(Reader.page({document=document},screen)=="One line.\nNext line." and saw_screen)
document.getTextFromPositions=function() return {} end
document.getCurrentPage=function() return 4 end
document.getPageCount=function() return 9 end
document.getPageXPointer=function(_,page) return "page"..page end
document.getTextFromXPointers=function(_,a,b,draw)
    assert(a=="page4" and b=="page5" and draw==false)
    return "via XPointer"
end
assert(Reader.page({document=document},screen)=="via XPointer")
document.getCurrentPage=function() return 9 end
assert(not Reader.page({document=document},screen))
document.getProps=function() return {language="pt_BR"} end
assert(Reader.source_language(document)=="pt-br")
assert(Reader.source_language({})=="en" and not Reader.language("en|zh"))

local samples={"A short sentence.",("é"):rep(400),("字"):rep(400),"Last."}
local parts=Reader.segments(table.concat(samples,"\n"))
assert(parts[1]==samples[1] and parts[#parts]==samples[#samples])
for _,part in ipairs(parts) do assert(#part<=500 and U.is_valid_utf8(part)) end
assert(table.concat(parts)==table.concat(samples))

local value={responseStatus=200,responseData={translatedText="译文"}}
local calls=0
local http={get_json=function(_,url,options)
    calls=calls+1
    assert(url=="https://api.mymemory.translated.net/get?q=A%20%26%20B&langpair=en%7Czh-CN")
    assert(options.auth==false and options.require_verified_tls and options.redirects==0 and options.retries==0)
    assert(not U.redact_url(url):find("A%%20"))
    return value
end}
assert(Reader.translate(http,"A & B","en").text=="译文")
assert(Reader.translate(http,"A & B","zh").error=="input" and calls==1)
value={responseStatus=403,quotaFinished=true}
assert(Reader.translate(http,"A & B","en").error=="quota")
value={responseStatus=400}
assert(Reader.translate(http,"A & B","en").error=="language")
http.get_json=function() error("private phrase must not reach the UI") end
assert(Reader.translate(http,"A & B","en").error=="network")

local Generation=require("miuread.translation_generation")
assert(Generation.can_offer_excerpt("[MiuReadTranslationMemberRequired]"))
assert(Generation.can_offer_excerpt("[MiuReadTranslationUnsupported]"))
assert(not Generation.can_offer_excerpt("[MiuReadTranslationTimeout]"))

-- Exercise the same reader entry used by the toolbar through initial consent,
-- automatic translation, segment navigation and the offline state.
local file=assert(io.open("miuread.koplugin/main.lua","rb"))
local source=file:read("*a")
file:close()
local method=assert(source:find("function Plugin:_show_reader_external_translation(",1,true))
local ending=assert(source:find("\nend\n",method,true))
local prefs,opened,requested={},nil,{}
local online=true
local host={store={
    get=function(_,key,default) if prefs[key]==nil then return default end;return prefs[key] end,
    set=function(_,key,value) prefs[key]=value end,
}}
local function widget(_,opts) return opts end
package.loaded["ui/widget/textviewer"]={new=widget}
package.loaded["util"]={htmlEntitiesToUtf8=function(text) return text end}
local config={Plugin=host,ConfirmBox={new=widget},
    UIManager={show=function(_,item) opened=item end,close=function(_,item) assert(opened==item);opened=nil end},
    Http={new=function() return {get_json=function(_,url)
        requested[#requested+1]=url
        return {responseStatus=200,responseData={translatedText="译文"}}
    end} end}}
setfenv(assert(loadstring(source:sub(method,ending+3))),setmetatable(config,{__index=_G}))()
function host:_reader_excerpt_snapshot() return {text="First paragraph.\nSecond paragraph.",document=document} end
function host:_reader_excerpt_valid() return true end
function host:_reader_excerpt_job(label,task,callback)
    assert(label=="mymemory-translation")
    callback({ok=true,value=task()})
    return true
end
function host:is_online() return online end
function host:toast() end
assert(host:_show_reader_external_translation() and #requested==0)
assert(opened.buttons_table[2][1].text=="翻译")
opened.buttons_table[2][1].callback()
assert(opened.ok_text=="发送并翻译" and #requested==0)
local confirm=opened
opened=nil
confirm.ok_callback()
assert(#requested==1 and requested[1]:find("First%%20paragraph"))
assert(opened.text=="原文\nFirst paragraph.\n\n译文\n译文")
opened.buttons_table[1][2].callback()
assert(#requested==2 and requested[2]:find("Second%%20paragraph"))
opened.buttons_table[1][1].callback()
assert(#requested==2 and opened.text:find("First paragraph.",1,true))
assert(host:_show_reader_external_translation() and #requested==3)
online=false
assert(host:_show_reader_external_translation() and #requested==3)
assert(opened.text=="First paragraph.")

-- Exercise the real worker configuration on Android with a deferred child.
local jobs,child,result={},nil,nil
package.loaded["ffi/util"]={
    isAndroid=function() return true end,
    runInSubProcess=function(task) child=task;return 1 end,
    isSubProcessDone=function() return child==nil end,
}
package.loaded["ui/uimanager"]={scheduleIn=function(_,_,task) jobs[#jobs+1]=task end}
package.loaded["miuread.subprocess_hygiene"]={close_inherited_sockets=function() end}
package.loaded["miuread.json"]={encode=function(value) return value end,decode=function(value) return value end}
package.loaded.logger={}
local worker_file
U.atomic_write=function(_,value) worker_file=value; return true end
U.read_file=function() return worker_file end
host.store.temp_dir="/test"
config.Async=require("miuread.async")
local job_start=assert(source:find("function Plugin:_reader_excerpt_job(",1,true))
local job_end=assert(source:find("\nend\n",job_start,true))
setfenv(assert(loadstring(source:sub(job_start,job_end+3))),setmetatable(config,{__index=_G}))()
for _,label in ipairs({"mymemory-translation","weread-translation-membership"}) do
    result=nil
    assert(host:_reader_excerpt_job(label,function() return label end,function(value) result=value end))
    assert(child and not result)
    child()
    child=nil
    table.remove(jobs,1)()
    assert(result.ok and result.value==label)
end
