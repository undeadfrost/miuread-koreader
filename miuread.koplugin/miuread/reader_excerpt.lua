local U=require("miuread.util")
local M={}
local MAX_SEGMENT=500
local BASE="https://api.mymemory.translated.net/get"

local function as_text(value)
    if type(value)=="table" then value=value.text end
    if type(value)~="string" or not U.is_valid_utf8(value) then return "" end
    return U.trim(value:gsub("\r\n","\n"):gsub("\r","\n"))
end

function M.page(ui,screen)
    local doc=ui and ui.document
    if not doc then return nil end
    if type(doc.getTextFromPositions)=="function" then
        local ok,selection=pcall(doc.getTextFromPositions,doc,{x=3,y=3},
            {x=screen:getWidth()-3,y=screen:getHeight()-4},true)
        local text=ok and as_text(selection) or ""
        if text~="" then return text end
    end
    if type(doc.getPageXPointer)~="function" or type(doc.getTextFromXPointers)~="function"
        or type(doc.getCurrentPage)~="function" or type(doc.getPageCount)~="function" then return nil end
    local ok,result=pcall(function()
        local page=doc:getCurrentPage(true)
        if not page or page>=doc:getPageCount(true) then return nil end
        local first,last=doc:getPageXPointer(page),doc:getPageXPointer(page+1)
        if first and last and first~="" and last~="" and first~=last then
            return as_text(doc:getTextFromXPointers(first,last,false))
        end
    end)
    return ok and result~="" and result or nil
end

function M.chapter_samples(ui,screen,bounds)
    local samples={}
    local document=ui and ui.document
    if bounds and document and type(document.getPageXPointer)=="function"
        and type(document.getTextFromXPointers)=="function" and type(document.getPageCount)=="function"
        and type(document.getPageFromXPointer)=="function" then
        pcall(function()
            local first=bounds.single and 1 or document:getPageFromXPointer(bounds.start)
            local last=bounds.ending and document:getPageFromXPointer(bounds.ending) or document:getPageCount()
            if not (first and last and first<=last) then return end
            local seen={}
            for _,page in ipairs({first,math.floor((first+last)/2),last-1}) do
                if page>=first and page<last and not seen[page] then
                    seen[page]=true
                    local a=page==first and bounds.start or document:getPageXPointer(page)
                    local b=document:getPageXPointer(page+1)
                    if a and b then
                        local text=as_text(document:getTextFromXPointers(a,b,false))
                        if text~="" then samples[#samples+1]=text end
                    end
                end
            end
        end)
    end
    if #samples==0 then
        local sample=M.page(ui,screen)
        if sample then samples[1]=sample end
    end
    return samples
end

function M.language(value)
    local language=U.trim(tostring(value or "")):lower():gsub("_","-")
    if language:match("^%a%a%a?$") or language:match("^%a%a%a?%-%a%a$") then return language end
end

function M.source_language(document)
    if document and type(document.getProps)=="function" then
        local ok,props=pcall(document.getProps,document)
        local language=ok and type(props)=="table" and M.language(props.language)
        if language and not language:match("^zh") and language~="und" then
            return language
        end
    end
    return "en"
end

function M.segments(text)
    local result={}
    for line in tostring(text or ""):gmatch("[^\n]+") do
        line=U.trim(line)
        while #line>MAX_SEGMENT do
            local length=MAX_SEGMENT
            while line:byte(length+1)>=128 and line:byte(length+1)<=191 do length=length-1 end
            local prefix=line:sub(1,length)
            local boundary=prefix:match(".*()%s")
            if boundary and boundary>=length/2 then length=boundary end
            result[#result+1]=U.trim(line:sub(1,length))
            line=U.trim(line:sub(length+1))
        end
        if line~="" then result[#result+1]=line end
    end
    return result
end

local function escape(value)
    return (value:gsub("[^%w%-%._~]",function(ch) return string.format("%%%02X",ch:byte()) end))
end

function M.translate(http,text,language)
    language=M.language(language)
    if not language or language:match("^zh") or #text==0 or #text>MAX_SEGMENT
        or not U.is_valid_utf8(text) then return {error="input"} end
    local ok,response=pcall(http.get_json,http,BASE.."?q="..escape(text).."&langpair="..escape(language.."|zh-CN"),{
        auth=false,require_verified_tls=true,redirects=0,retries=0,rate_limit_retries=0,rate_limit_fail_fast=true,
        rate_limit_scope="mymemory-translation",timeout={4,9},max_response_bytes=96*1024,
    })
    if not ok then
        local limited=type(response)=="string" and response:find("MiuReadRateLimit",1,true)
        return {error=limited and "quota" or "network"}
    end
    if type(response)~="table" then return {error="response"} end
    if response.quotaFinished==true or tonumber(response.responseStatus)==429 then return {error="quota"} end
    if tonumber(response.responseStatus)~=200 then return {error="language"} end
    local translated=as_text(type(response.responseData)=="table" and response.responseData.translatedText)
    if translated=="" or translated==text then return {error="response"} end
    return {text=translated}
end

return M
