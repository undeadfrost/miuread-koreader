package.path="miuread.koplugin/?.lua;miuread.koplugin/?/init.lua;"..package.path

local Reading=require("miuread.comment_reading")
assert(Reading.preload_enabled({}))
assert(Reading.preload_enabled({sync={comment_auto_preload=true}}))
assert(not Reading.preload_enabled({sync={comment_auto_preload=false}}))

local chapter_map={
    {uid="cover",structural=true},{uid="72"},{uid="section",structural=true},{uid="73"},
}
local toc={toc={{page=1},{page=2},{page=4},{page=5}}}
function toc:getTocIndexByPage(where)
    for i=#self.toc,1,-1 do
        if self.toc[i].page<=where then return i end
    end
end
local ui={document={},toc=toc}
local uid,first,following=Reading.chapter(ui,{chapter_map=chapter_map},3)
assert(uid=="72" and first==2 and following==4)
assert(Reading.next_uid(chapter_map,uid)=="73")
assert(Reading.next_uid(chapter_map,"73")==nil)
assert(Reading.chapter(ui,{chapter_map=chapter_map},4)==nil)
assert(Reading.chapter(ui,{chapter_map={{uid="unmatched"}}},3)==nil)
assert(Reading.chapter(ui,{chapter_uid="72"},1)=="72")

local state={}
Reading.observe(state,2)
Reading.bind(state,"book","72",first,following)
assert(not Reading.observe(state,3,true))
assert(Reading.observe(state,4,true).uid=="72")

state={}
Reading.observe(state,2)
Reading.bind(state,"book","72",first,following)
Reading.observe(state,3,false) -- even an adjacent jump breaks the sequence
assert(not Reading.observe(state,4,true))
state={}
Reading.observe(state,8)
Reading.bind(state,"book","standalone",1,nil)
assert(not Reading.at_end(state,8)) -- restored directly onto the last page
state={}
Reading.observe(state,1)
Reading.bind(state,"book","standalone",1,nil)
Reading.observe(state,2,true)
assert(Reading.at_end(state,2).uid=="standalone")

local files,chapters={},{}
package.loaded["miuread.util"]={
    id_name=function(s) return s end,
    read_file=function(p) return files[p] end,
    file_exists=function(p) return files[p]~=nil end,
    atomic_write=function(p,v) files[p]=v;return true end,
}
package.loaded["libs/libkoreader-lfs"]={
    dir=function(path)
        local names={}
        for file in pairs(files) do
            local name=file:sub(#path+2)
            if file:sub(1,#path+1)==path.."/" and not name:find("/",1,true) then
                names[#names+1]=name
            end
        end
        local index=0
        return function() index=index+1;return names[index] end
    end,
}
package.loaded["miuread.thought_database"]={
    chapter_exists=function(_,_,id) return chapters[id]~=nil end,
    cached_chapters=function() return chapters end,
    clear_chapter=function(_,_,id) chapters[id]=nil;return true end,
}
local cleared_replies={}
package.loaded["miuread.review_replies"]={
    clear_chapter=function(_,_,id) cleared_replies[id]=true;return true end,
}
package.loaded["miuread.thoughts"]={clear_memory_cache=function() end}

local cache=require("miuread.public_comment_cache")
local store={book_cache_path=function(_,id) return "/books/"..id end}
local prefix="/books/book/"
assert(cache.track(store,"book","read"))
assert(cache.track(store,"book","pinned"))
assert(cache.track(store,"book","unread"))
assert(cache.finish(store,"book","read",100))
assert(cache.finish(store,"book","pinned",100))
assert(cache.track(store,"book","pinned",true))
files[prefix.."comment-marks-read.json"]="read marks"
files[prefix.."comment-marks-pinned.json"]="retained marks"
files[prefix.."thoughts/legacy.json"]="legacy"
files[prefix.."personal_thoughts.json"]="personal"
for _,chapter in ipairs({"read","pinned","legacy","unread"}) do chapters[chapter]=true end
assert(cache.track(store,"book","legacy")) -- never reclassify an older cache as automatic
assert(not cache.finish(store,"book","legacy",100))
assert(#cache.candidates(store,"book",{now=100+cache.TTL-1})==0)
assert(#cache.candidates(store,"book",{now=100+cache.TTL,protected={book="read"}})==0)

local remove=os.remove
os.remove=function(p) files[p]=nil;return true end
assert(cache.prune_book(store,"book",{now=100+cache.TTL})==1)
assert(cleared_replies.read and not chapters.read and not files[prefix.."comment-marks-read.json"])
assert(chapters.pinned and chapters.legacy and chapters.unread)
assert(cache.prune_book(store,"book",{manual=true})==2)
assert(chapters.pinned and files[prefix.."comment-marks-pinned.json"])
assert(cache.prune_book(store,"book",{manual=true,include_manual=true})==1)
assert(files[prefix.."personal_thoughts.json"]=="personal")
os.remove=remove

print("OK: next chapter, forward reading, 48h retention, manual pins, and personal notes")
