-- Account and chapter identity must survive a switch from an online chapter to a whole book.
package.path="./miuread.koplugin/?.lua;"..package.path
local root=assert(arg[1])
local files,encoded={},{}
package.loaded["miuread.json"]={
    encode=function(row) encoded[#encoded+1]=row;return tostring(#encoded) end,
    decode=function(body) return require("miuread.util").copy(assert(encoded[tonumber(body)])) end,
    is_null=function() return false end,
}
package.loaded["libs/libkoreader-lfs"]={attributes=function()
    return {mode="file",size=100,modification=10}
end}
package.loaded["miuread.http"]={}
package.loaded["miuread.thoughts"]={}
package.loaded["miuread.thought_database"]={load_checkpoint=function() return {} end}
package.loaded["miuread.source_position"]={readCachedChapter=function() error("foreign offsets must not be read") end}
local U=require("miuread.util")
package.loaded.util={trim=U.trim,splitToChars=function(text)
    local parts={}
    for part in text:gmatch("[^\128-\191][\128-\191]*") do parts[#parts+1]=part end
    return parts
end,splitToArray=function(text)
    local parts={}
    for part in text:gmatch("[^-]+") do parts[#parts+1]=part end
    return parts
end}
U.read_file=function(path) return files[path] end
U.atomic_write=function(path,body)
    files[path]=body
    if path==root.."/local_book_bindings.json" then
        local f=assert(io.open(path,"wb"))
        assert(f:write(body))
        assert(f:close())
    end
    return true
end

local Binding=require("miuread.local_book_binding")
local books,stats=Binding.search_books({books={},results={
    {scope=16,books={{bookInfo={bookId="WEB_123_1",title="网文",format="txt"}}}},
    {scope=14,books={{bookInfo={bookId="234",title="有声书"}}}},
    {scope=17,books={{bookInfo={book_id="345",title="电子书",publisher="出版社"}},
        {bookId="CB_upload",title="个人上传书"},{title="缺少 ID"}}},
}},true)
assert(#books==2 and books[1].bookId=="WEB_123_1" and books[2].publisher=="出版社")
assert(stats.returned==5 and stats.invalid==1 and stats.excluded==2)
local _,empty_stats=Binding.search_books({books={},results={}},true)
assert(empty_stats.returned==0,"empty search groups are not malformed books")
assert(not Binding.is_store_book_id("CB_alt") and not Binding.is_store_book_id("../999"))
local Map=require("miuread.local_chapter_map")
assert(Map.candidate_title("《示例书》","示例书（修订版）"))
assert(not Map.candidate_title("示例书","示例书二"))
local chapter_candidates=Map.chapter_candidates({{title="第二十一章 新篇"}},1,{
    {chapterUid="4001",title="第21章 新篇（上）"},
    {chapterUid="4002",title="第二十二章 下篇"},
})
assert(#chapter_candidates==1 and chapter_candidates[1].chapterUid=="4001")
local evidence=("足够长的章内正文"..string.rep("甲乙丙丁",14).."与两端字符均不同的最后一个句子和页尾")
assert(Map.prove_chapter_samples({"屏幕当前页没有正文",evidence},"本章标题"..evidence))
assert(not Map.prove_chapter_samples({evidence},evidence..evidence))
local file=assert(io.open("miuread.koplugin/main.lua","rb"))
local plugin_source=file:read("*a")
file:close()
local start=assert(plugin_source:find("function Plugin:_schedule_upload_comment_association(",1,true))
local stop=assert(plugin_source:find("function Plugin:_local_book_search_dialog(",start,true))
local reader,task,quiet_runs={},nil,0
local schedule_env={Plugin=reader,HOME_SESSION={},reader_close_active=function() return false end,
    UIManager={scheduleIn=function(_,_,callback) task=callback end}}
setfenv(assert(loadstring(plugin_source:sub(start,stop-1))),setmetatable(schedule_env,{__index=_G}))()
reader.ui={document={}}
reader.interactive_network_async={busy=function() return false end}
function reader:_comment_binding_key() return "uploaded", {title="示例书"} end
function reader:logged_in() return true end
function reader:_network_radio_hint() return true end
function reader:_thoughts_enabled() return true end
function reader:_reader_background_idle() return true end
function reader:_public_comment_scope() return {chapter_uid="1"} end
function reader:_linked_comment_target() end
function reader:_local_book_search(title,after,quiet)
    assert(title=="示例书" and type(after)=="function" and quiet)
    quiet_runs=quiet_runs+1
    return true
end
reader:_schedule_upload_comment_association({chapter_uid="1"})
local stale=assert(task)
reader.ui.document={}
stale()
assert(quiet_runs==0,"discard an automatic search after a document switch")
reader:_schedule_upload_comment_association({chapter_uid="1"})
assert(task~=stale)
task()
task=nil
reader:_schedule_upload_comment_association({chapter_uid="1"})
assert(quiet_runs==1 and task==nil,"reuse the background attempt instead of searching repeatedly")
local Reading=require("miuread.comment_reading")
local Locator=require("miuread.comment_locator")
local Sync=require("miuread.comment_sync")
local store={data_dir=root}
function store:book_cache_path(id) return self.data_dir.."/"..id end
function store:book_dir(id) return self:book_cache_path(id) end

local key=assert(Binding.upload_key("42","CB_123-1"))
local other=Binding.upload_key("43","CB_123-1")
assert(not Binding.upload_key("42","123") and not Binding.upload_key("","CB_123-1"))
local binding=Binding:new(store)
local remote={bookId=105,title="书城版"}
local remote_rows={
    {chapterUid="1",title="第1章 初访"},
    {chapterUid="2",title="第二章"},
    {chapterUid="3",title="下一章"},
    {chapterUid="4",title="另一章"},
}
assert(not binding:bind(key,{bookId="CB_other"},remote_rows))
assert(binding:bind(key,remote,remote_rows))
assert(not binding:for_path(other))
assert(not binding:for_path(Binding.upload_key("42","CB_other")))
local catalog={
    {uid="78",title="第一章 初访"},
    {uid="83",title="第二章"},
    {uid="126",title="下一章"},
}
local online={chapter_uid="83",chapter_map={catalog[2]},progress_source_book_version=2}
local whole={chapter_map=catalog,progress_source_book_version=2}
local book={catalog=catalog,catalog_complete=true,version=2}
local ui={document={}}
local uid=assert(Reading.chapter(ui,online,nil))
local function target(record,id)
    local rows,index=Map.upload_rows(record,book,id)
    return Map.targets(binding:for_path(key),rows,index)[1]
end
assert(target(online,uid).chapterUid=="2" and target(whole,uid).chapterUid=="2")
assert(target(whole,Reading.next_uid(catalog,uid)).chapterUid=="3")
assert(not binding:assign(key,uid,remote.bookId,"missing",false))
assert(binding:assign(key,uid,remote.bookId,"4",true))
binding=Binding:new(store)
assert(target(online,uid).chapterUid=="4" and target(whole,uid).chapterUid=="4")
assert(binding:clear_assignment(key,uid))
assert(target(online,uid).chapterUid=="2")
catalog[3].title="第二章"
assert(not target(online,uid))
catalog[3].title="下一章"
assert(Map.title_key("第1章 《初访》")=="初访")
assert(Map.title_key("第一章 旅途")~="初访")
assert(binding:bind(key,{bookId=106,title="另一版本"},remote_rows))
assert(not binding:books(key)["105"] and binding:books(key)["106"])
assert(binding:bind(key,remote,remote_rows))

local exact="可在上传版唯一核对的引文"
local repeated="这个相同的引文重复两次"
local off_chapter="这段文字只在另一个章节"
local doc={file="/whole.epub",getScreenBoxesFromPositions=function() end,
    compareXPointers=function(_,a,b)
        a,b=tonumber(a),tonumber(b)
        return a==b and 0 or (a<b and 1 or -1)
    end,
    findAllText=function(_,quote)
        if quote==exact then return {{start="110",["end"]="120"},{start="210",["end"]="220"}} end
        if quote==repeated then return {{start="133",["end"]="143"},{start="140",["end"]="150"}} end
        if quote==off_chapter then return {{start="224",["end"]="234"}} end
        error("missing quote should not search")
    end,
    getTextFromXPointers=function(_,a,_,draw)
        assert(draw==false)
        return {text=a=="110" and exact or (a=="224" and off_chapter or repeated)}
    end}
local bounds={start="100",ending="200"}
assert(Locator.find(doc,exact,bounds).start=="110")
local _,err=Locator.find(doc,repeated,bounds)
assert(err=="ambiguous_quote")
assert(not Locator.find(doc,off_chapter,bounds))
ui.document=doc
local range_marks={{range="0-12",markText=exact},{range="20-30",markText=repeated},
    {range="30-40",markText=off_chapter},{range="40-50",markText=""}}
local groups={}
for _,row in ipairs(range_marks) do groups[#groups+1]={range=row.range,mark_only=true} end
local function positions(shape)
    return {reference=true,local_document=true,local_bounds=shape=="whole" and bounds or {single=true},
        location_get=function() return binding:locations(key,105,"2","83:"..shape) end,
        location_save=function(rows) return binding:save_locations(key,105,"2",rows,"83:"..shape) end}
end
local anchors,stats=Locator.resolve(store,nil,ui,"105","2",positions("whole"),groups,range_marks)
assert(#anchors==1 and stats.unmatched==3 and anchors[1].book_id=="105" and anchors[1].chapter_uid=="2")
assert(binding:locations(key,105,"2","83:whole")["0-12"].xpointer_start=="110")
assert(not next(binding:locations(key,105,"2","83:single")))
doc.file="/single.epub"
function doc:findAllText(quote)
    assert(quote==exact)
    return {{start="8",["end"]="18"}}
end
function doc:getTextFromXPointers() return exact end
assert(#Locator.resolve(store,nil,ui,"105","2",positions("single"),{groups[1]},range_marks)==1)
assert(binding:locations(key,105,"2","83:single")["0-12"].xpointer_start=="8")
assert(not next(binding:locations(other,105,"2","83:single")))

local api={}
local mark_count,review_count,source_count=0,0,0
function api:underlines(id,chapter)
    assert(id=="105" and (chapter=="2" or chapter=="3"))
    mark_count=mark_count+1
    return {bookId=id,chapterUid=chapter,underlines={{range="0-12"},{range="30-40"}}}
end
function api:readreviews(id,chapter,batch)
    assert(id=="105" and (chapter=="2" or chapter=="3") and #batch<=20)
    assert(batch[#batch].range=="30-40" and batch[#batch].count==1)
    review_count=review_count+1
    return {bookId=id,chapterUid=chapter,reviews={
        {range="030-040",pageReviews={{reviewId="public",content="公开想法",abstract=off_chapter}}},
        {range="40-50",pageReviews={{reviewId="wrong",content="忽略",abstract=exact}}},
    }}
end
local reader={eink_comment_source=function(_,id,chapter)
    assert(id=="105")
    source_count=source_count+1
    return exact,"text",1,chapter=="3"
end}
local sync=Sync:new(api,store)
local bare=assert(sync:fetch_marks("105","2"))
assert(not Sync.marks_fresh(bare,true) and Sync.marks_fresh(bare,false))
local marks=assert(sync:fetch_marks("105","2",{reference=true,reader=reader}))
assert(marks.underlines[1].markText==exact and marks.underlines[2].markText==off_chapter, table.concat({marks.underlines[1].markText,marks.underlines[2].markText,mark_count,review_count,source_count},"|"))
assert(mark_count==1 and review_count==1 and source_count==1 and Sync.marks_fresh(marks,true))
assert(sync:fetch_marks("105","2",{reference=true,reader=reader}).underlines[1].markText==exact)
assert(mark_count==1 and review_count==1 and source_count==1)
local limited=assert(sync:fetch_marks("105","3",{reference=true,reader=reader}))
assert(limited.underlines[1].markText=="" and limited.underlines[2].markText==off_chapter)
assert(not sync:load_marks("CB_123-1","83"))
assert(binding:unbind(key,"105") and not next(binding:books(key)))
assert(sync:load_marks("105","2")) -- Unlinking leaves shared public caches intact.
os.remove(root.."/local_book_bindings.json")





