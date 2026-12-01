local source_file=assert(io.open("miuread.koplugin/main.lua","rb"))
local source=source_file:read("*a")
source_file:close()
local first=assert(source:find("local function install_home_screensaver_patch()",1,true))
local last=assert(source:find("\nend\n",first,true))
local stock_calls,checks=0,{}
local screensaver={setup=function(self)
    stock_calls=stock_calls+1
    self.ui={}
    self.screensaver_type="random_image"
end}
local shown=true
local cover_owner={ui={},store={},
    _home_effective_lockscreen_style=function() return "fit" end,
    _is_recent_resource=function(_,path) return path~="/online.epub" end,
    _home_lockscreen_sources_for_reader=function(_,path) return {path..".jpg"} end}
local reader_manager={}
package.loaded["ui/screensaver"]=screensaver
package.loaded["miuread.online_cache"]={is_online_file=function(_,path) return path=="/online.epub" end}
package.loaded["apps/reader/readerui"]=reader_manager
package.loaded["apps/filemanager/filemanager"]={}
package.loaded["apps/filemanager/filemanagerbookinfo"]={getCoverImage=function(_,document,path)
    assert(path=="/recent.epub" or path=="/online.epub")
    if path=="/online.epub" then assert(document==reader_manager.instance.document) end
    return {path=path}
end}
package.loaded["miuread.cover_render"]={render_screen=function(sources,width,height,style,image)
    assert(width==100 and height==200 and style=="fit")
    local path=image and image.path or "/online.epub"
    assert(sources[1]==path..".jpg")
    checks[#checks+1]=path
    return {cover=path}
end}
local env={Device={screen={getWidth=function() return 100 end,getHeight=function() return 200 end}},
    lfs={attributes=function(path) if path~="/missing.epub" then return "file" end end},
    logger={info=function() end,warn=function() end},
    HomeView={is_shown=function() return shown end,current=function() return {} end},
    HOME_SESSION={recent_read_snapshot={file="/missing.epub"}},
    G_reader_settings={readSetting=function(_,key) assert(key=="lastfile");return "/recent.epub" end},
    home_owner=function() return cover_owner end,
    normalized_reader_file=function(path) return path end,unpack_args=unpack}
assert(setfenv(assert(loadstring(source:sub(first,last+3).."\nreturn install_home_screensaver_patch()")),
    setmetatable(env,{__index=_G}))())
screensaver:setup(nil)
assert(screensaver.image.cover=="/recent.epub" and stock_calls==0)
shown=false
reader_manager.instance={document={file="/online.epub"}}
screensaver:setup("suspend")
assert(screensaver.image.cover=="/online.epub" and stock_calls==1 and #checks==2)
screensaver:setup("poweroff")
assert(stock_calls==2 and #checks==2)
