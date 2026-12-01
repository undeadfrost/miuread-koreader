-- beta.27: local EPUB <-> WeRead catalog associations. This is *only*
-- community metadata, not a cloud reading session or a book download record.
local Json=require("miuread.json")
local U=require("miuread.util")
local lfs=require("libs/libkoreader-lfs")
local Binding={};Binding.__index=Binding
local function hash_chunk(hash,text)
    for i=1,#text do hash=(hash*33+text:byte(i))%4294967296 end
    return hash
end
function Binding.fingerprint(path)
    if type(path)~="string" or not path:lower():match("%.epub$") then return nil end
    local attr=lfs.attributes(path)
    if not attr or attr.mode~="file" then return nil end
    local file=io.open(path,"rb")
    if not file then return nil end
    local size=tonumber(attr.size) or 0
    local start=file:read(8192) or ""
    if size>8192 then file:seek("set",math.max(0,size-8192)) end
    local ending=file:read(8192) or ""
    file:close()
    local hash=hash_chunk(hash_chunk(5381,start),ending)
    return string.format("%d-%08x",size,hash)
end
function Binding:new(store)
    local root=tostring(store and store.data_dir or "")
    return setmetatable({path=root.."/local_book_bindings.json",data=nil},self)
end
function Binding.upload_key(account,id)
    account,id=tostring(account or ""),tostring(id or "")
    if not account:match("^%d+$") or not id:match("^CB_[%w_%-]+$") then return nil end
    return "upload:"..account..":"..id
end
function Binding.is_store_book_id(id)
    return type(id)=="string" and #id<=128 and id:match("^[%w_%-]+$")~=nil
        and not id:match("^CB_") and not id:match("^MP_")
end

function Binding.search_books(data,upload)
    local Bookstore=require("miuread.bookstore_data")
    local books,stats={}, {returned=0,invalid=0,excluded=0}
    local groups={[0]=true,[10]=true,[16]=true,[17]=true}
    local function visit(row,depth,eligible)
        if type(row)~="table" or next(row)==nil or depth>5 then return end
        if type(row.books)=="table" or type(row.results)=="table" or type(row.updated)=="table"
            or type(row.data)=="table" or #row>0 then
            local scope=tonumber(row.scope)
            local allowed=eligible and (scope==nil or groups[scope]==true)
            for _,list in ipairs({row.books or false,row.results or false,row.updated or false,row.data or false,row}) do
                if list==row then
                    for _,child in ipairs(list) do visit(child,depth+1,allowed) end
                else
                    visit(list,depth+1,allowed)
                end
            end
        else
            stats.returned=stats.returned+1
            local book=Bookstore.book(row)
            if not book then stats.invalid=stats.invalid+1
            elseif upload and (not eligible or not Binding.is_store_book_id(book.bookId)) then
                stats.excluded=stats.excluded+1
            else
                book.catalog=row.catalog
                books[#books+1]=book
            end
        end
    end
    visit(data,0,true)
    return books,stats
end

local function upload_key(key)
    return type(key)=="string" and key:match("^upload:%d+:CB_[%w_%-]+$")~=nil
end
function Binding:_all()
    if self.data then return self.data end
    local data={version=1,files={}}
    local file=io.open(self.path,"rb")
    if file then
        local body=file:read("*a");file:close()
        local ok,result=pcall(Json.decode,body or "")
        if ok and type(result)=="table" and type(result.files)=="table" then data=result end
    end
    data.uploads=type(data.uploads)=="table" and data.uploads or {}
    self.data=data
    return data
end
function Binding:_save()
    local ok,encoded=pcall(Json.encode,self:_all())
    if not ok then return false,encoded end
    local saved,err=U.atomic_write(self.path,encoded,true)
    if not saved then self.data=nil end
    return saved,err
end
function Binding:for_path(path,create)
    local cloud=upload_key(path)
    local fp=cloud and path or Binding.fingerprint(path)
    if not fp then return nil,nil end
    local data=self:_all()
    local files=cloud and data.uploads or data.files
    local entry=files[fp]
    if not entry and create then
        entry={books={},manual={},locations={}}
        files[fp]=entry
    end
    return entry,fp
end
function Binding:books(path)
    local entry=self:for_path(path)
    return entry and entry.books or {}
end
function Binding:bind(path,book,chapters)
    local id=tostring(book and (book.bookId or book.book_id) or "")
    if id=="" then return false,"bookId missing" end
    local cloud=upload_key(path)
    if cloud and not Binding.is_store_book_id(id) then return false,"请选择微信读书书城版" end
    local result={bookId=id,title=tostring(book.title or book.name or id),author=tostring(book.author or ""),catalog={}}
    for _,ch in ipairs(chapters or {}) do
        local uid=tostring(ch.chapterUid or ch.uid or ch.chapter_uid or "")
        if uid~="" and (not cloud or not ch.structural) then
            result.catalog[#result.catalog+1]={chapterUid=uid,title=tostring(ch.title or "")}
        end
    end
    if #result.catalog==0 then return false,"书城版无可匹配章节" end
    local entry=self:for_path(path,true)
    if not entry then return false,"invalid EPUB" end
    if cloud and not entry.books[id] then entry.books,entry.manual,entry.locations={},{},{} end
    entry.books[id]=result
    return self:_save()
end
function Binding:unbind(path,id)
    local entry=self:for_path(path)
    if not entry then return false,"not bound" end
    id=tostring(id or "")
    entry.books[id]=nil
    for local_idx,list in pairs(entry.manual or {}) do
        for i=#list,1,-1 do if list[i].bookId==id then table.remove(list,i) end end
        if #list==0 then entry.manual[local_idx]=nil end
    end
    return self:_save()
end
function Binding:assign(path,index,book_id,uid,append)
    local entry=self:for_path(path)
    if not entry or not entry.books[tostring(book_id)] then return false,"book not bound" end
    index=upload_key(path) and tostring(index or "") or tostring(math.floor(tonumber(index) or 0))
    if index=="" or index=="0" or tostring(uid or "")=="" then return false,"invalid chapter" end
    local row={bookId=tostring(book_id),chapterUid=tostring(uid)}
    if upload_key(path) then
        local found=false
        for _,chapter in ipairs(entry.books[row.bookId].catalog) do
            if chapter.chapterUid==row.chapterUid then found=true;break end
        end
        if not found then return false,"书城版章节不存在" end
        append=false
    end
    local assignments=append and (entry.manual[index] or {}) or {}
    for _,existing in ipairs(assignments) do
        if existing.bookId==row.bookId and existing.chapterUid==row.chapterUid then return true end
    end
    assignments[#assignments+1]=row
    entry.manual[index]=assignments
    return self:_save()
end
function Binding:clear_assignment(path,index)
    local entry=self:for_path(path)
    if not entry then return false end
    entry.manual[tostring(index)]=nil
    return self:_save()
end
-- Positions for locally-imported EPUBs never share the downloaded-book DB's
-- chapter/range key. The document fingerprint is the primary cache namespace.
function Binding:locations(path,book_id,uid,local_index)
    local entry=self:for_path(path)
    local key=tostring(book_id)..":"..tostring(uid)..":"..tostring(local_index or "")
    return entry and entry.locations and entry.locations[key] or {}
end
function Binding:save_locations(path,book_id,uid,rows,local_index)
    local entry=self:for_path(path,true)
    if not entry then return false,"invalid EPUB" end
    entry.locations=entry.locations or {}
    local key=tostring(book_id)..":"..tostring(uid)..":"..tostring(local_index or "")
    local saved=entry.locations[key] or {}
    for _,row in ipairs(rows or {}) do
        if tostring(row.range or "")~="" then saved[tostring(row.range)]=row end
    end
    entry.locations[key]=saved
    return self:_save()
end
return Binding
