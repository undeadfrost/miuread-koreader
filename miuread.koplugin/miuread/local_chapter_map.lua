-- beta.27: normalized TOC matching, manual mappings, and quote-based evidence.
-- Mapping is scoped to the local EPUB. Never interprets server offsets as CRe XPointer.
local M={}
function M.title_key(value)
    local text=tostring(value or ""):lower()
    text=text:gsub("^%s+",""):gsub("%s+$","")
    for _,marker in ipairs({"章","节","回","卷","篇","部"}) do
        local next_text,count=text:gsub("^第.-"..marker.."%s*", "", 1)
        if count>0 then text=next_text;break end
    end
    text=text:gsub("^chapter%s*[%d%.%-]+[%s:%.%-]*","")
    text=text:gsub("^[%d%.%-%s]+",""):gsub("^、", "")
    text=text:gsub("[%s%p]","")
    for _,punctuation in ipairs({"。","，","：","；","！","？","《","》","【","】","（","）"}) do
        text=text:gsub(punctuation,"")
    end
    return text
end

local function book_key(text)
    return (tostring(text or ""):lower():gsub("%s+",""):gsub("《",""):gsub("》",""))
end

function M.same_book_title(a,b)
    local title=book_key(a)
    return title~="" and title==book_key(b)
end

function M.book_search_title(title)
    title=tostring(title or "")
    for _,separator in ipairs({"（","(","：",":","【","〔"}) do
        local boundary=title:find(separator,1,true)
        if boundary then title=title:sub(1,boundary-1) end
    end
    return title:gsub("^%s+",""):gsub("%s+$",""):gsub("《",""):gsub("》","")
end

function M.candidate_title(a,b)
    local left,right=book_key(M.book_search_title(a)),book_key(M.book_search_title(b))
    return left~="" and left==right
end

function M.match_book(upload,candidates)
    local key=book_key
    local title,author=key(upload and upload.title),key(upload and upload.author)
    if title=="" or author=="" then return nil end
    local exact,id
    for _,book in ipairs(candidates or {}) do
        local candidate_id=tostring(book.bookId or "")
        if candidate_id:match("^%d+$") and key(book.title)==title and key(book.author)==author then
            if id and id~=candidate_id then return nil end
            exact,id=book,candidate_id
        end
    end
    return exact
end

function M.prove_chapter_sample(sample,body)
    local U=require("miuread.util")
    local Source=require("miuread.eink_progress_source")
    local excerpt=Source.compact_text(sample)
    local text=Source.compact_text(body)
    local count=U.utf8_len(excerpt)
    if count<48 then return false end
    local first=U.utf8_sub(excerpt,1,24)
    local last=U.utf8_sub(excerpt,count-23,count)
    local a=text:find(first,1,true)
    if not a or first==last or text:find(first,a+1,true) then return false end
    local b=text:find(last,a+#first,true)
    return b~=nil and b-a<=#excerpt+128 and not text:find(last,b+1,true)
end

function M.prove_chapter_samples(samples,body)
    for _,sample in ipairs(samples or {}) do
        if M.prove_chapter_sample(sample,body) then return true end
    end
    return false
end
function M.snapshot(ui)
    local toc=ui and ui.toc
    if not toc then return {} end
    if type(toc.toc)~="table" and type(toc.fillToc)=="function" then
        pcall(toc.fillToc,toc)
    end
    local rows={}
    for index,row in ipairs(toc.toc or {}) do
        rows[#rows+1]={index=index,title=tostring(row.title or row.text or ""),
            xpointer=row.xpointer or row.xp,page=row.page or row.pageno}
    end
    return rows
end
function M.current_index(ui)
    local toc=ui and ui.toc
    if not toc or type(toc.getTocIndexByPage)~="function" then return nil end
    local xp=ui.rolling and ui.rolling.xpointer
    local doc=ui.document
    if (not xp or xp=="") and doc and type(doc.getXPointer)=="function" then
        local ok,value=pcall(doc.getXPointer,doc);if ok then xp=value end
    end
    if not xp then return nil end
    local ok,index=pcall(toc.getTocIndexByPage,toc,xp)
    index=ok and tonumber(index) or nil
    if index and index>=1 then return math.floor(index) end
end
local function number_of(v) return tonumber(v or 0) or 0 end
local function chapter_uid(row)
    return tostring(row and (row.uid or row.chapterUid or row.chapter_uid) or "")
end

function M.upload_rows(record,book,current_uid)
    local chapter_map=record.chapter_map or {}
    local version=tonumber(record.progress_source_book_version)
    local book_version=tonumber(book.version)
    if version==0 then version=nil end
    if book_version==0 then book_version=nil end
    local catalog=book.catalog_complete and (not version or not book_version or version==book_version)
        and book.catalog or chapter_map
    local rows,index={},nil
    for _,row in ipairs(catalog or {}) do
        local uid=chapter_uid(row)
        if uid~="" and not row.structural then
            rows[#rows+1]={key=uid,title=tostring(row.title or row.chapterTitle or "")}
            if uid==current_uid then index=#rows end
        end
    end
    if not index and current_uid and current_uid~="" then
        local title=""
        for _,row in ipairs(chapter_map) do
            if chapter_uid(row)==current_uid then title=tostring(row.title or row.chapterTitle or "");break end
        end
        rows[#rows+1]={key=current_uid,title=title}
        index=#rows
    end
    return rows,index
end

local function matching_title(title,cloud)
    local key=M.title_key(title)
    if cloud and key=="" then return tostring(title or ""):gsub("%s","") end
    return key
end

local numerals={["零"]=0,["〇"]=0,["一"]=1,["二"]=2,["两"]=2,["三"]=3,["四"]=4,["五"]=5,
    ["六"]=6,["七"]=7,["八"]=8,["九"]=9}
local magnitudes={["十"]=10,["百"]=100,["千"]=1000}
function M.chapter_number(title)
    local text=tostring(title or ""):gsub("^%s+","")
    local digits=text:match("^第(.-)章") or text:match("^第(.-)回") or text:lower():match("^chapter%s+(%d+)")
    if not digits then return nil end
    if digits:match("^%d+$") then
        local number=tonumber(digits)
        if number and number>0 then return number end
        return nil
    end
    local total,pending,previous,has_unit=0,nil,10000,false
    for character in digits:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        local unit=magnitudes[character]
        local digit=numerals[character]
        if unit then
            if unit>=previous or pending==0 then return nil end
            total=total+(pending or 1)*unit
            pending,previous,has_unit=nil,unit,true
        elseif digit then
            if has_unit and pending and pending~=0 then return nil end
            pending=(not has_unit and pending or 0)*10+digit
        else return nil end
    end
    local number=total+(pending or 0)
    if number>0 then return number end
end

function M.targets(entry,local_rows,index)
    if not entry then return {} end
    index=number_of(index)
    if index<1 then return {} end
    local local_row=local_rows[index]
    if not local_row then return {} end
    local manual=entry.manual and entry.manual[tostring(local_row.key or index)]
    if type(manual)=="table" and #manual>0 then
        local out={}
        for _,target in ipairs(manual) do
            local book=entry.books[target.bookId]
            if book then
                for _,remote in ipairs(book.catalog or {}) do
                    if tostring(remote.chapterUid)==tostring(target.chapterUid) then
                        out[#out+1]={bookId=target.bookId,book=book,chapterUid=target.chapterUid,
                            title=remote.title,manual=true,local_index=index}
                        break
                    end
                end
            end
        end
        return out
    end
    local cloud=local_row.key~=nil
    local key=matching_title(local_row.title,cloud)
    if key=="" then return {} end
    local same_title=true
    local number=cloud and M.chapter_number(local_row.title)
    if cloud then
        for i,row in ipairs(local_rows) do
            if i~=index then
                if matching_title(row.title,true)==key then same_title=false end
                if number and M.chapter_number(row.title)==number then number=nil end
            end
        end
    end
    -- A unique remote chapter title in a single bound book is sufficient.
    -- For multiple books (anthologies), each may contribute an exact title.
    local candidates={}
    for id,book in pairs(entry.books or {}) do
        local found,numbered={},{}
        for _,remote in ipairs(book.catalog or {}) do
            if same_title and matching_title(remote.title,cloud)==key then found[#found+1]=remote end
            if number and M.chapter_number(remote.title)==number then numbered[#numbered+1]=remote end
        end
        local remote=#found==1 and found[1] or nil
        if not remote and #numbered==1 then
            local candidate=numbered[1]
            local local_title,remote_title=M.title_key(local_row.title),M.title_key(candidate.title)
            if local_title=="" or remote_title=="" or local_title==remote_title then remote=candidate end
        end
        if remote then
            candidates[#candidates+1]={bookId=id,book=book,chapterUid=remote.chapterUid,
                title=remote.title,manual=false,local_index=index}
        end
    end
    table.sort(candidates,function(a,b) return a.bookId<b.bookId end)
    return candidates
end

function M.chapter_candidates(local_rows,index,remote)
    local row=local_rows[index]
    if not row then return {} end
    local title=M.title_key(row.title)
    local number=M.chapter_number(row.title)
    local candidates,seen={},{}
    for _,chapter in ipairs(remote) do
        local uid=tostring(chapter.chapterUid or "")
        if uid~="" and not seen[uid] and ((title~="" and M.title_key(chapter.title)==title)
            or (number and number==M.chapter_number(chapter.title))) then
            candidates[#candidates+1]=chapter
            seen[uid]=true
        end
    end
    if #candidates==0 and #local_rows>1 then
        for i=math.max(1,index-1),math.min(#remote,index+1) do
            candidates[#candidates+1]=remote[i]
        end
    end
    return candidates
end
function M.bounds(ui,local_rows,index)
    local doc=ui and ui.document
    local start=local_rows[index]
    local next_row=local_rows[index+1]
    if not start or not doc then return nil end
    local function xp(row)
        if not row then return nil end
        if row.xpointer then return row.xpointer end
        if tonumber(row.page) and type(doc.getPageXPointer)=="function" then
            local ok,value=pcall(doc.getPageXPointer,doc,tonumber(row.page))
            if ok then return value end
        end
    end
    local first=xp(start)
    if not first then return nil end
    return {start=first,ending=xp(next_row),local_index=index}
end
-- Check cached public quote snippets against the current local TOC interval.
-- This runs only on an explicit user action, not at every page turn.
function M.vote_for_current(ui,local_rows,index,remote_books,load_groups,quote_finder)
    local doc=ui and ui.document
    local bounds=M.bounds(ui,local_rows,index)
    if not quote_finder and (not bounds or not bounds.ending or not doc or
        type(doc.findAllText)~="function" or type(doc.compareXPointers)~="function") then
        return nil,"本地章节边界不足，无法按原文匹配"
    end
    local votes={}
    local attempts=0
    for id,book in pairs(remote_books or {}) do
        for _,chapter in ipairs(book.catalog or {}) do
            local groups=load_groups(id,chapter.chapterUid) or {}
            local score=0
            local seen_quotes={}
            for _,group in ipairs(groups) do
                for _,thought in ipairs(group.texts or {}) do
                    local quote=tostring(thought.abstract or "")
                    if #quote>=18 and #quote<=450 and attempts<60 and not seen_quotes[quote] then
                        seen_quotes[quote]=true
                        attempts=attempts+1
                        local ok,hits
                        if quote_finder then
                            if quote_finder(quote) then score=score+1 end
                        else ok,hits=pcall(doc.findAllText,doc,quote,true,0,16,false,0) end
                        if ok and type(hits)=="table" then
                            for _,hit in ipairs(hits) do
                                local x0,x1=hit.start,hit["end"]
                                if x0 and x1 then
                                    local a,b=pcall(doc.compareXPointers,doc,bounds.start,x0)
                                    local c,d=pcall(doc.compareXPointers,doc,x1,bounds.ending)
                                    if a and b~=-1 and c and d==1 then score=score+1;break end
                                end
                            end
                        end
                    end
                    if score>=3 or attempts>=60 then break end
                end
                if score>=3 or attempts>=60 then break end
            end
            if score>=2 then votes[#votes+1]={bookId=id,chapterUid=chapter.chapterUid,
                title=chapter.title,score=score} end
            if attempts>=60 then break end
        end
        if attempts>=60 then break end
    end
    if doc and type(doc.clearSelection)=="function" then pcall(doc.clearSelection,doc) end
    table.sort(votes,function(a,b) return a.score>b.score end)
    if #votes==0 then return nil,"无足够原文证据，请手动选择章节" end
    if #votes>1 and votes[1].score==votes[2].score then return nil,"多个章节同分，请手动选择" end
    return votes[1]
end
return M
