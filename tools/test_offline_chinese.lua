package.path="./miuread.koplugin/?.lua;"..package.path
package.loaded["miuread.json"]={}
local base=assert(arg[1]).."/offline-chinese"
local function mkdir(path)
    if TEST_MKDIR then return TEST_MKDIR(path) end
    return os.execute("mkdir -p '"..path.."'")==0
end
assert(mkdir(base))

local function read(path)
    local f=io.open(path,"rb")
    if not f then return nil end
    local data=f:read("*a")
    f:close()
    return data
end
local function write(path,data)
    local f=assert(io.open(path,"wb"))
    assert(f:write(data))
    assert(f:close())
end

local files,dirs={}, {[base]=true}
package.loaded["libs/libkoreader-lfs"]={
    attributes=function(path,key)
        local data=read(path)
        local info=dirs[path] and {mode="directory"} or data and {mode="file",size=#data,modification=9}
        if not info then return nil end
        if key then return info[key] end
        return info
    end,
    mkdir=function(path) dirs[path]=true;return mkdir(path) end,
    dir=function() return function() end end,
}
local source_xhtml=[=[<?xml version="1.0" encoding="utf-8"?>
<html xmlns="http://www.w3.org/1999/xhtml"><head><title>書</title><style>p<!-- x < y --></style><script>if (x < y) a = "書";</script></head>
<body><p id="書" data-foo="a > b">看書&amp;學習&#x6587;圖<span>書</span>😀</p><!-- 書 --><![CDATA[書]]></body></html>]=]
local preview_xhtml=source_xhtml:gsub("看書&amp;學習&#x6587;圖<span>書","看书&amp;学习&#x6587;图<span>书")
local epub_members={
    {"mimetype","application/epub+zip"},
    {"META-INF/container.xml",'<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0"><rootfiles><rootfile full-path="OEBPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles></container>'},
    {"OEBPS/book.opf",'<package xmlns="http://www.idpf.org/2007/opf" version="3.0"><manifest><item id="page" href="page.xhtml" media-type="application/xhtml+xml"/></manifest><spine><itemref idref="page"/></spine></package>'},
    {"OEBPS/page.xhtml",source_xhtml},
    {"OEBPS/cover.png","\0\1\2\3"},
}
local reader={}
function reader:new() return self end
function reader:open() return true end
function reader:iterate()
    local i=0
    return function()
        i=i+1
        local member=epub_members[i]
        if member then return {path=member[1],mode="file",index=i,size=#member[2]} end
    end
end
function reader:extractToMemory(index) return epub_members[index][2] end
function reader:extractToPath(index,path)
    write(path,epub_members[index][2])
    files[path]=true
    return true
end
function reader:close() end
package.loaded["ffi/archiver"]={Reader=reader}
local conversions=0
local corrupt=false
package.loaded["ffi/util"]={execute=function(program,c,cfg,i,input,o,output)
    assert(program=="/engine/opencc" and c=="-c" and i=="-i" and o=="-o")
    local simplified=cfg=="/engine/dict/t2s.json"
    assert(simplified or cfg=="/engine/dict/s2t.json")
    local value=assert(read(input))
    if TEST_OPENCC then
        value=TEST_OPENCC(value,simplified and "t2s" or "s2t")
    else
        local map=simplified and {{"書","书"},{"學","学"},{"習","习"},{"圖","图"}}
            or {{"书","書"},{"学","學"},{"习","習"},{"图","圖"}}
        for _,pair in ipairs(map) do value=value:gsub(pair[1],pair[2]) end
    end
    conversions=conversions+1
    write(output,corrupt and value:gsub("書","圖書") or value)
    files[input],files[output]=true,true
    return 0
end}

local U=require("miuread.util")
U.remove_tree=function(path)
    for entry in pairs(files) do
        if entry:sub(1,#path+1)==path.."/" then os.remove(entry);files[entry]=nil end
    end
    os.remove(path)
end
local Chinese=require("miuread.offline_chinese")
local original=base.."/book.txt"
local work=base.."/tmp"
local txt=base.."/preview.txt"
local epub=base.."/book.epub"
local result=base.."/preview.epub"
local data="\239\187\191看书。😀\r\n\r\n学习、图书 & 1\n"
write(original,data)
local preview=Chinese.build(original,"s2t","/engine",work,txt)
assert(preview.changed and preview.path==original and preview.file==txt)
assert(read(txt)=="\239\187\191看書。😀\r\n\r\n學習、圖書 & 1\n")
assert(read(original)==data)
assert(not Chinese.build(original,"t2s","/engine",work,txt..".unused").changed)
assert(not read(txt..".unused"))
corrupt=true
assert(not pcall(Chinese.build,original,"s2t","/engine",work,txt..".invalid"))
assert(not read(txt..".invalid") and read(original)==data)
corrupt=false

-- Exercise the provider entry point and verify the cache, annotations and
-- history still see the same file identity after the displayed copy loads.
local opened={}
local provider={loadDocument=function(doc,full)
    assert(full)
    opened[#opened+1]=doc.file
    if doc.file==doc.invalid then return false end
    doc._loaded=true
    return true
end}
assert(Chinese.install(provider) and Chinese.install(provider))
Chinese.select(preview)
local doc={file=original,annotations={xpointer="/body/p/text().2"}}
assert(provider.loadDocument(doc,true))
assert(opened[1]==txt and doc.file==original and doc._miuread_offline_chinese_mode=="s2t")
assert(doc.annotations.xpointer=="/body/p/text().2")
local failing={file=original,invalid=txt}
assert(provider.loadDocument(failing,true))
assert(opened[2]==txt and opened[3]==original and not failing._miuread_offline_chinese_mode)
assert(not Chinese.view(original) and not read(txt))
local stale=Chinese.build(original,"s2t","/engine",work,txt)
Chinese.select(stale)
write(original,data.."updated")
assert(provider.loadDocument({file=original},true))
assert(opened[#opened]==original and not Chinese.view(original) and not read(txt))

write(epub,"fixture source")
local converted=Chinese.build(epub,"t2s","/engine",work,result)
assert(converted.changed and read(epub)=="fixture source")
local packed=assert(read(result))
assert(packed:sub(1,4)=="PK\003\004" and packed:find("mimetypeapplication/epub+zip",1,true))
assert(packed:find(preview_xhtml,1,true) and not packed:find(source_xhtml,1,true))
assert(packed:find(epub_members[5][2],1,true) and conversions==5)
epub_members[#epub_members+1]={"../outside","unchanged"}
assert(not pcall(Chinese.build,epub,"t2s","/engine",work,result..".invalid"))
assert(not read(result..".invalid"))
local excerpt=Chinese.convert_excerpt("看書。\n學習圖書\n","t2s","/engine",base.."/page")
assert(excerpt=="看书。\n学习图书\n" and not read(base.."/page") and not read(base.."/page.out"))
