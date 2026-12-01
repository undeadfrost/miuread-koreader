local U=require("miuread.util")
local lfs=require("libs/libkoreader-lfs")
local M={}
local active
local MAX_MEMBER=32*1024*1024
local MAX_BOOK=160*1024*1024

function M.engine(root,device)
    if not device or device.model~="KindleVoyage" then return nil end
    local base=root.."/libs/kindlepw2/opencc"
    if lfs.attributes(base.."/opencc","mode")=="file" then return base end
end

function M.supported(path)
    local suffix=tostring(path or ""):lower():match("%.([a-z]+)$")
    return suffix=="txt" or suffix=="epub"
end

local function stamp(path)
    local info=lfs.attributes(path)
    if not info or info.mode~="file" then return nil end
    return tostring(info.size)..":"..tostring(info.modification)
end

function M.view(path)
    return active and active.path==path and active or nil
end

function M.release_other(path)
    if active and active.path~=path then
        os.remove(active.file)
        active=nil
    end
end

function M.clear_abandoned(temp)
    local cutoff=os.time()-86400
    for _,path in ipairs(U.list(temp)) do
        local name=path:match("/([^/]+)$")
        local file=name and (name:match("^(.-)%.work$") or name)
        if file and file:match("^zh%-view%-%d+%-%d+%.%a+$")
            and M.supported(file) and (not active or path~=active.file) then
            local modified=lfs.attributes(path,"modification")
            if modified and modified<cutoff then U.remove_tree(path) end
        end
    end
end

-- Only the CRE load call sees the rendition path. DocumentRegistry,
-- DocSettings, history and annotations continue to identify the source file.
function M.install(provider)
    if not provider or type(provider.loadDocument)~="function" then return false end
    if provider._miuread_offline_chinese then return true end
    local load=provider.loadDocument
    provider.loadDocument=function(doc,full_document)
        local original=doc.file
        local view=M.view(original)
        if doc._loaded or not view then return load(doc,full_document) end
        if stamp(original)~=view.stamp then
            M.release_other(nil)
            return load(doc,full_document)
        end
        doc.file=view.file
        local ok,result=pcall(load,doc,full_document)
        doc.file=original
        if ok and result then
            doc._miuread_offline_chinese_mode=view.mode
            return result
        end
        M.release_other(nil)
        return load(doc,full_document)
    end
    provider._miuread_offline_chinese=true
    return true
end

function M.select(view)
    local previous=active
    active=view
    return previous
end

-- Match character boundaries in UTF-16 as well as Unicode and preserve
-- whitespace exactly. Refuse a rendition that could move existing anchors.
local function position_shape(text)
    return (text:gsub("[%z\1-\127\194-\244][\128-\191]*",function(ch)
        if ch:match("^%s$") then return ch end
        return #ch==4 and "W" or "x"
    end))
end

local function candidate_segment(text)
    return text:find("[\228-\233][\128-\191][\128-\191]")~=nil
end

local function lines(text,convert)
    return (text:gsub("[^\r\n]+",function(line)
        if not candidate_segment(line) then return line end
        return convert(line)
    end))
end

local function xhtml_body(text,convert)
    local lower=text:lower()
    local cursor,body_start=1,nil
    local parts={}
    local function append(value) parts[#parts+1]=value end
    while true do
        local first=text:find("<",cursor,true)
        if not first then
            assert(not body_start,"未找到 XHTML 正文结束标签")
            append(text:sub(cursor))
            break
        end
        local section=text:sub(cursor,first-1)
        if body_start then
            -- Preserve all entity spellings, including numeric references;
            -- no synthetic tags or extra text nodes are introduced.
            local chunks,at={},1
            for start_at,end_at in section:gmatch("()&[#%w]+;()") do
                chunks[#chunks+1]=lines(section:sub(at,start_at-1),convert)
                chunks[#chunks+1]=section:sub(start_at,end_at-1)
                at=end_at
            end
            chunks[#chunks+1]=lines(section:sub(at),convert)
            section=table.concat(chunks)
        end
        append(section)
        local finish
        if text:sub(first,first+3)=="<!--" then
            finish=assert(text:find("-->",first+4,true),"XHTML 注释未结束")+2
        elseif text:sub(first,first+8)=="<![CDATA[" then
            finish=assert(text:find("]]>",first+9,true),"XHTML CDATA 未结束")+2
        else
            local quote
            for at=first+1,#text do
                local char=text:sub(at,at)
                if quote then
                    if char==quote then quote=nil end
                elseif char=="'" or char=='"' then quote=char
                elseif char==">" then finish=at;break end
            end
            assert(finish,"XHTML 标签未结束")
            local tag=lower:sub(first,finish)
            local closing,name=tag:match("^<%s*(/?)%s*([%w:_%-]+)")
            if name=="body" then body_start=closing~="/" and true or nil end
            if closing~="/" and (name=="style" or name=="script") and not tag:match("/%s*>$") then
                local _,ending=lower:find("</"..name.."%s*>",finish+1)
                finish=assert(ending,"XHTML 脚本或样式未结束")
            end
        end
        append(text:sub(first,finish))
        cursor=finish+1
    end
    return table.concat(parts)
end

local function archive_sources(path,work)
    local archiver=require("ffi/archiver")
    local archive=archiver.Reader:new()
    if not archive:open(path) then error("无法读取 EPUB") end
    local entries={{name="mimetype",source="application/epub+zip"}}
    local seen,total,mimetype={},0,false
    local ok,err=pcall(function()
        for item in archive:iterate() do
            local name=item.path
            assert(type(name)=="string" and name~="" and not name:find("\\",1,true)
                and not name:match("^/") and not ("/"..name.."/"):find("/../",1,true)
                and not seen[name],"EPUB 文件目录不受支持")
            seen[name]=true
            if item.mode=="file" then
                local size=tonumber(item.size) or -1
                total=total+size
                assert(size>=0 and size<=MAX_MEMBER and total<=MAX_BOOK,"EPUB 超出当前设备的转换容量")
                if name=="mimetype" then
                    mimetype=archive:extractToMemory(item.index)=="application/epub+zip"
                else
                    assert(name~="META-INF/encryption.xml","此 EPUB 含受保护的内容")
                    local data=work.."/item-"..tostring(item.index)
                    assert(archive:extractToPath(item.index,data),"无法读取 EPUB 内容")
                    entries[#entries+1]={name=name,source={path=data},
                        xhtml=name:lower():match("%.x?html?$")~=nil}
                end
            else
                assert(item.mode=="directory","EPUB 包含不支持的文件类型")
            end
        end
        assert(not archive.err and mimetype and seen["META-INF/container.xml"],"EPUB 文件目录不完整")
    end)
    archive:close()
    if not ok then error(err,0) end
    return entries
end

local function execute_opencc(engine,mode,input_path,output_path)
    local status=require("ffi/util").execute(engine.."/opencc","-c",engine.."/dict/"..mode..".json",
        "-i",input_path,"-o",output_path)
    assert(status==0,"离线简繁转换程序未能运行")
end

function M.convert_excerpt(text,mode,engine,temp)
    assert(mode=="t2s" or mode=="s2t","不支持此简繁转换")
    local output=temp..".out"
    local ok,value=pcall(function()
        assert(U.atomic_write(temp,text,true))
        execute_opencc(engine,mode,temp,output)
        local converted=assert(U.read_file(output,true))
        assert(U.is_valid_utf8(converted),"离线转换结果无效")
        return converted
    end)
    os.remove(temp)
    os.remove(output)
    if not ok then error(value,0) end
    return value
end

function M.build(path,mode,engine,work,target)
    assert(M.supported(path) and (mode=="t2s" or mode=="s2t"),"不支持此书的简繁切换")
    local source_stamp=assert(stamp(path),"原书不存在")
    assert(U.mkdir(work),"暂时无法建立转换目录")
    local input,output
    local success,result=pcall(function()
        local format=path:lower():match("%.([a-z]+)$")
        local entries=format=="epub" and archive_sources(path,work) or nil
        local input_path,output_path=work.."/input.txt",work.."/output.txt"
        local function walk(convert,write)
            if not entries then
                local size=assert(U.file_size(path),"无法读取原书")
                assert(size<=MAX_MEMBER,"TXT 超出当前设备的转换容量")
                local data=assert(U.read_file(path,true),"无法读取原书")
                assert(U.is_valid_utf8(data) and not data:find("\0",1,true),"仅支持 UTF-8 TXT")
                local converted=lines(data,convert)
                if write and converted~=data then assert(U.atomic_write(target,converted,true)) end
                return
            end
            for _,entry in ipairs(entries) do
                if entry.xhtml then
                    local data=assert(U.read_file(entry.source.path,true))
                    assert(U.is_valid_utf8(data) and not data:find("\0",1,true),"EPUB 正文须为 UTF-8")
                    local converted=xhtml_body(data,convert)
                    if write and converted~=data then assert(U.atomic_write(entry.source.path,converted,true)) end
                end
            end
        end
        input=assert(io.open(input_path,"wb"))
        local count=0
        walk(function(line)
            count=count+1
            assert(input:write(line,"\n"))
            return line
        end,false)
        assert(input:close());input=nil
        if count==0 then return {changed=false} end
        execute_opencc(engine,mode,input_path,output_path)
        output=assert(io.open(output_path,"rb"))
        local changed=false
        local function next_line(line)
            local new=assert(output:read("*l"),"离线转换结果不完整")
            assert(U.is_valid_utf8(new) and position_shape(new)==position_shape(line)
                and new:gsub("[\128-\255]","")==line:gsub("[\128-\255]",""),
                "此书的转换会改变阅读位置，已保留原文")
            changed=changed or new~=line
            return new
        end
        walk(next_line,true)
        assert(output:read("*l")==nil and stamp(path)==source_stamp,"原文件已变化，请重新切换")
        if entries and changed then require("miuread.epub")._stream_zip(target,entries) end
        return {file=target,path=path,mode=mode,stamp=source_stamp,changed=changed}
    end)
    if input then input:close() end
    if output then output:close() end
    U.remove_tree(work)
    if not success or not result.changed then os.remove(target) end
    if not success then error(result,0) end
    return result
end

return M
