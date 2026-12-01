package.path="./miuread.koplugin/?.lua;"..package.path
local directory=assert(arg[1])
local path=directory.."/settings.lua"
local backup=path..".backup"
local logger={info=function() end,warn=function() end,err=function() end}
package.loaded.logger=logger
package.loaded.datastorage={}
package.loaded["libs/libkoreader-lfs"]={attributes=function(filename,key)
    local file=io.open(filename,"rb")
    if not file then return nil end
    local size=file:seek("end")
    file:close()
    local attrs={mode="file",size=size}
    return key and attrs[key] or attrs
end}
package.loaded["miuread.json"]={}
package.loaded["miuread.download_database"]={get_download_queue=function() return {} end,
    set_download_queue=function() return true end,get_download_state=function() return {} end}
local settings={}
function settings:open(filename)
    return setmetatable({data=assert(loadfile(filename))()},{__index=self})
end
function settings:readSetting(key) return self.data[key] end
function settings:saveSetting(key,value) self.data[key]=value end
package.loaded.luasettings=settings
package.loaded.dump=function() error("simple settings should use the built-in serializer") end
local U=require("miuread.util")
U.atomic_write=function(filename,content)
    local file=assert(io.open(filename,"wb"))
    assert(file:write(content)); assert(file:close())
    return true
end

assert(U.atomic_write(path,[[return {library={book={},other={}},sessions={
    book={progress_epoch=3,last_file="/books/book.epub",pending_progress={progress_sequence=7}},
    other={pending_progress={progress_sequence=4}}}}]]))
local Store=require("miuread.store")
local function open()
    return setmetatable({db=settings:open(path),settings_path=path,settings_backup_path=backup,
        prefetch_dir=directory.."/prefetch"},Store)
end
local stale=open()
local live=open()
assert(live:forget_book_local_state("book"))
local persisted=open()
local deleted=persisted:session("book")
assert(not persisted:book("book") and not deleted.pending_progress and not deleted.last_file)
assert(deleted.progress_epoch==4 and persisted:session("other").pending_progress.progress_sequence==4)
local _,old_saved=live:save_session("book",{progress_epoch=3,pending_progress={progress_sequence=8}})
assert(not old_saved and not open():session("book").pending_progress)

local _,saved=persisted:save_session("book",{last_file="/new/book.epub",progress_epoch=4,
    pending_progress={progress_sequence=1}})
assert(saved)
local _,stale_saved=stale:save_session("book",{progress_epoch=3,
    pending_progress={progress_sequence=9},last_file="/old/book.epub"})
assert(stale_saved)
local newer=open():session("book")
assert(newer.pending_progress.progress_sequence==1 and newer.last_file=="/new/book.epub")
