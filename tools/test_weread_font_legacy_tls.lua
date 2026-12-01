package.path="miuread.koplugin/?.lua;"..package.path

local base=(arg and arg[1]) or os.getenv("TMPDIR") or "/tmp"
local mkdir=os.execute
local original_getenv,original_popen=os.getenv,io.popen
local quote=function(s) return "'"..s:gsub("'","'\\''").."'" end
local ca="/reader/ca-home/data/ca-bundle.crt"
local function file_exists(path)
    local f=io.open(path,"rb")
    if f then f:close();return true end
    return false
end
package.loaded.fontlist={fontdir=base}
package.loaded["miuread.util"]={
    shell_quote=quote,
    file_exists=function(path) return path==ca or file_exists(path) end,
    mkdir=function(path) return mkdir("mkdir -p "..quote(path))==0 end,
}
package.loaded["ffi/freetype"]={newFaceSize=function() return true end}
os.getenv=function(name)
    if name=="KOREADER_DIR" then return "/reader/ca-home" end
    return original_getenv(name)
end

local archive="PK\003\004"..string.rep("a",65522)
local http_status,exit_code="200","000"
local calls=0
io.popen=function(command)
    calls=calls+1
    assert(command:find("curl -q --proto '=https'",1,true))
    assert(command:find("--cacert "..quote(ca),1,true))
    assert(not command:find("--insecure",1,true) and not command:find("--location",1,true))
    assert(command:find("--max-filesize 41943040",1,true))
    local stream=archive.."MiuRead-HTTP-"..http_status.." MiuRead-exit-"..exit_code
    local index=1
    return {
        read=function(_,bytes)
            if index>#stream then return nil end
            local block=stream:sub(index,index+bytes-1)
            index=index+#block
            return block
        end,
        close=function() end,
    }
end

local Fonts=require("miuread.weread_font_download")
local staged=0
Fonts.extract_archive=function(path,font,stage)
    local f=assert(io.open(path,"rb"))
    assert(f:read("*a")==archive)
    f:close()
    local target=assert(io.open(stage,"wb"))
    target:write("OTTO"..font.file)
    target:close()
    staged=staged+1
end
local legacy={download_to_file=function(_,_,_,options)
    assert(options.require_verified_tls and options.auth==false and options.redirects==0)
    error("network request failed: verified HTTPS unavailable",0)
end}
local installed=Fonts.install(legacy,12)
assert(file_exists(installed) and staged==1 and calls==1)
assert(Fonts.install(legacy,12)==installed and calls==1)

local rejected={download_to_file=function() error("hostname does not match certificate",0) end}
local ok,err=pcall(Fonts.install,rejected,5)
assert(not ok and err:find("hostname does not match certificate",1,true) and calls==1)
local stem=Fonts.temporary_stem()
http_status="302"
ok,err=pcall(Fonts.install,legacy,5,stem)
assert(not ok and err:find("HTTP 302",1,true) and calls==2 and staged==1)
assert(not file_exists(stem..".zip.part") and not file_exists(stem..".font.part"))
http_status,exit_code="000","060"
ok,err=pcall(Fonts.install,legacy,5,stem)
assert(not ok and err:find("证书校验失败",1,true) and staged==1)
assert(not file_exists(stem..".zip.part"))
os.remove(installed)
io.popen,os.getenv=original_popen,original_getenv

print("Verified font downloads use a bounded, certificate-checked legacy transport only when required")
