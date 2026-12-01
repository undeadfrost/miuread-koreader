local U=require("miuread.util")
local lfs=require("libs/libkoreader-lfs")
local Database=require("miuread.thought_database")
local Thoughts=require("miuread.thoughts")
local Replies=require("miuread.review_replies")

local Cache={TTL=48*60*60}

local function marker(root,uid) return root.."/comment-cache-"..uid..".state" end
local function marks(root,uid) return root.."/comment-marks-"..uid..".json" end
local function legacy(root,uid) return root.."/thoughts/"..uid..".json" end

local function each_file(root,visit)
    local ok,iter,state=pcall(lfs.dir,root)
    if ok and type(iter)=="function" then
        for name in iter,state do
            if name~="." and name~=".." then visit(name) end
        end
    end
end

-- The reader owns retention metadata. Workers can update public payloads
-- without racing a manual pin or marking a chapter as finished.
function Cache.track(store,book_id,chapter_uid,manual)
    local uid=U.id_name(chapter_uid)
    local root=store:book_cache_path(book_id)
    local path=marker(root,uid)
    local previous=U.read_file(path,true)
    if manual then
        return previous=="manual" or U.atomic_write(path,"manual",true)
    end
    if previous then return true end
    -- Keep pre-upgrade caches whose provenance is unknown.
    if U.file_exists(marks(root,uid)) or U.file_exists(legacy(root,uid))
        or Database.chapter_exists(store,book_id,uid) then return true end
    return U.atomic_write(path,"auto",true)
end

function Cache.finish(store,book_id,chapter_uid,now)
    local path=marker(store:book_cache_path(book_id),U.id_name(chapter_uid))
    if U.read_file(path,true)~="auto" then return false end
    return U.atomic_write(path,"auto "..tostring(now or os.time()),true)
end

function Cache.list_books(store,book_id)
    if book_id then return {U.id_name(book_id)} end
    local ids={}
    each_file(store.cache_books_dir,function(id)
        if U.id_name(id)==id and lfs.attributes(store:book_cache_path(id),"mode")=="directory" then
            ids[#ids+1]=id
        end
    end)
    table.sort(ids)
    return ids
end

function Cache.candidates(store,book_id,options)
    local root=store:book_cache_path(book_id)
    local ids={}
    each_file(root,function(name)
        local uid=name:match("^comment%-cache%-(.+)%.state$")
        if not uid and options.manual then uid=name:match("^comment%-marks%-(.+)%.json$") end
        if uid then ids[uid]=true end
    end)
    if options.manual then
        for uid in pairs(Database.cached_chapters(store,book_id)) do ids[uid]=true end
        each_file(root.."/thoughts",function(name)
            local uid=name:match("^(.+)%.json$")
            if uid then ids[uid]=true end
        end)
    end
    local selected={}
    for uid in pairs(ids) do
        if not (options.protected and options.protected[book_id]==uid) then
            local policy=U.read_file(marker(root,uid),true)
            local finished=tonumber((policy or ""):match("^auto (%d+)$"))
            if (options.manual and (options.include_manual or policy~="manual"))
                or (finished and (options.now or os.time())-finished>=Cache.TTL) then
                selected[#selected+1]=uid
            end
        end
    end
    return selected
end

local function remove(path)
    if not U.file_exists(path) then return true end
    return os.remove(path)
end

function Cache.prune_book(store,book_id,options)
    local root=store:book_cache_path(book_id)
    local removed=0
    local selected=Cache.candidates(store,book_id,options)
    for _,uid in ipairs(selected) do
        if Replies.clear_chapter(store,book_id,uid)
            and remove(marks(root,uid)) and remove(legacy(root,uid))
            and Database.clear_chapter(store,book_id,uid)
            and remove(marker(root,uid)) then removed=removed+1 end
    end
    if #selected>0 then Thoughts.clear_memory_cache() end
    return removed,#selected
end

return Cache
