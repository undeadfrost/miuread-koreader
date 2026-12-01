package.path="./miuread.koplugin/?.lua;"..package.path
local paths={
    ["/data/prefetch/book/1-clean.epub"]="file",
    ["/data/prefetch/book/2-notes.txt"]="file",
    ["/data/prefetch/book/3-online.epub"]="file",
    ["/data/prefetch/book/4-clean.epub"]="directory",
    ["/data/prefetch/book/document-online.pdf"]="file",
    ["/data/prefetch/alias"]="link",
    ["/books/ordinary.epub"]="file",
}
local function attributes(path,key)
    local mode=paths[path]
    if key=="mode" then return mode end
    return mode and {mode=mode,size=100} or nil
end
package.loaded["libs/libkoreader-lfs"]={attributes=attributes,symlinkattributes=attributes}
package.loaded["miuread.json"]={encode=function(value) return value end,decode=function(value) return value end}
package.loaded["miuread.subprocess_hygiene"]={close_inherited_sockets=function() end}
package.loaded["ui/uimanager"]={scheduleIn=function() end}
package.loaded.logger={}
local launches=0
package.loaded["ffi/util"]={
    runInSubProcess=function(task) launches=launches+1; task(); return launches end,
    isSubProcessDone=function() return true end,
}
local U=require("miuread.util")
local payload
U.atomic_write=function(_,value) payload=value; return true end
U.read_file=function() return payload end
local original_remove=os.remove
os.remove=function(path) paths[path]=nil; return true end

local Store={data_dir="/data",prefetch_dir="/data/prefetch",cache_books_dir="/data/cache",
    covers_dir="/data/covers",temp_dir="/data/tmp",books_root=function() return "/books" end}
local CacheCleanupTask=require("miuread.cache_cleanup_task")
local task=CacheCleanupTask:new(Store)
local policy={mode="prefetch_delete"}
local result
local function done(value) result=value end
for _,path in ipairs({"/data/prefetch/book/3-online.epub","/data/prefetch/book/document-online.pdf",
    "/data/prefetch/book/4-clean.epub","/data/prefetch/../5-clean.epub",
    "/data/prefetch/alias/1-clean.epub","/books/ordinary.epub"}) do
    assert(task:start({path},done,policy) and not result.ok and launches==0,path)
end
assert(task:start({"/data/prefetch/book/1-clean.epub","/data/prefetch/book/2-notes.txt"},done,policy))
task:_finish(task.job)
assert(result.ok and result.removed==2 and result.freed_bytes==200)
assert(paths["/books/ordinary.epub"] and paths["/data/prefetch/book/3-online.epub"])
os.remove=original_remove

-- Check that the menu reconciles successful removals even on a partial error.
local source=assert(io.open("miuread.koplugin/main.lua","rb"))
local body=source:read("*a")
source:close()
local first=assert(body:find("function Plugin:_clear_prefetched_chapters(",1,true))
local last=assert(body:find("\nend\n",first,true))
local confirmations,pruned,scanned=0,0,0
local owner={
    store={reload=function() end,prune_missing_files=function() end,
        prune_hidden_prefetch=function() pruned=pruned+1 end},
    _guard_cache_action=function() return false end,
    _prefetch_cleanup_candidates=function()
        scanned=scanned+1
        return {{file="hidden.epub"}},{"hidden.epub"},0
    end,
    _run_cache_cleanup=function(_,files,options)
        assert(files[1]=="hidden.epub" and options.policy.mode=="prefetch_delete")
        options.on_complete({ok=false,removed=0})
        assert(pruned==0)
        options.on_complete({ok=false,removed=1})
        assert(pruned==1)
    end,
}
local env={Plugin=owner,ConfirmBox={new=function(_,options) return options end},
    UIManager={show=function(_,dialog) confirmations=confirmations+1; dialog.ok_callback() end}}
setfenv(assert(loadstring(body:sub(first,last+3))),setmetatable(env,{__index=_G}))()
owner:_clear_prefetched_chapters("book")
assert(confirmations==1 and scanned==2 and pruned==1)
