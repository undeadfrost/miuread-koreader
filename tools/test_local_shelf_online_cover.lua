-- Main-entry checks for local library refresh and first online-cover preparation.
package.path="./miuread.koplugin/?.lua;"..package.path
package.loaded.datastorage={}
package.loaded.luasettings={}
package.loaded.pluginloader={}
package.loaded["libs/libkoreader-lfs"]={}
package.loaded["miuread.local_library"]={normalize=function(path) return tostring(path or "") end}
package.loaded["miuread.util"]={}
local Unified=require("miuread.unified_library")
local file=assert(io.open("miuread.koplugin/main.lua","rb"))
local main=file:read("*a"); file:close()
local function method(plugin, name, env)
    local first=assert(main:find("function Plugin:"..name.."(",1,true))
    local last=assert(main:find("\nend\n",first,true))
    env.Plugin=plugin
    setfenv(assert(loadstring(main:sub(first,last+3),name)),setmetatable(env,{__index=_G}))()
end

local hero={title="Previously opened"}
local root="/books"
local known={paths={[root.."/remote/shared.epub"]="weread"},fanqie_dirs={}}
local types={{file=root.."/remote/shared.epub",title="Download"},
    {file=root.."/a/shared.epub",title="Same filename",modified_at=15},
    {file=root.."/b/shared.epub",title="Same filename",modified_at=20},
    {file=root.."/b/shared.epub",title="Same file again",modified_at=20}}
local old={file=root.."/a/shared.epub",title="Same filename",unified_source="local",modified_at=15,last_opened=42,
    cover_path="/covers/a.png"}
local cloud={file=root.."/remote/shared.epub",unified_source="weread",title="Download"}
local host={_home_hero=hero,_home_active_section="device",_home_sections={device={rows={old}},shelf={rows={cloud}}},
    _home_unified_raw={device={old}},_home_unified_all={old,cloud},_home_managed_files=known}
local shown=true
method(host,"_home_apply_local_inline_section",{UnifiedLibrary=Unified,HomeView={is_shown=function() return shown end}})
function host:_home_preferences() return {library_filters={device={source="local",sort="recent"}}} end
function host:_home_local_rows(_,all_books) assert(all_books); return types end
function host:_home_local_empty_text(count) return count==0 and "empty" or nil end
function host:_home_bump_section_revision(section) assert(section=="device") end
function host:_home_rebuild_row_indexes() end
function host:_active_reader_ui() return false end
function host:_home_background_blocked() return false end
function host:_home_modal_surface_active() return false end
function host:_home_resume_visible_work_after_idle() end
local renders=0
function host:_home_apply_section(section)
    assert(section=="device" and self._home_hero==hero)
    renders=renders+1
end
assert(host:_home_apply_local_inline_section()==2 and renders==1)
assert(host._home_sections.device.count==#host._home_sections.device.rows)
assert(host._home_sections.device.rows[1].file==old.file and host._home_sections.device.rows[1].cover_path==old.cover_path)
assert(#host._home_unified_all==3 and host._home_sections.shelf.rows[1]==cloud)
host._home_active_section="shelf"
types={types[1]}
assert(host:_home_apply_local_inline_section()==0 and renders==1)
assert(host._home_sections.device.empty=="empty" and #host._home_unified_all==1)

local todo,fetches={},{}
local session={reader_session_book_id="a",reader_session_file="/online/a/1.epub",reader_session_active=true}
local cover_store={covers_dir="/covers"}
local cache,shown_cover,cancelled={},nil,0
local network, is_idle=true,true
local cover_host={store=cover_store}
local function scheduled()
    local callback=table.remove(todo,1)
    assert(callback)()
end
method(cover_host,"_schedule_online_reader_cover",{
    HOME_SESSION=session,
    normalized_reader_file=function(path) return path end,
    home_owner=function() end,
    reader_close_active=function() return false end,
    UIManager={scheduleIn=function(_,_,callback) todo[#todo+1]=callback end},
    Async={new=function()
        return {available=function() return true end,
            cancel=function() cancelled=cancelled+1 end,
            run=function(_,key,worker,done)
                assert(key=="online-reader-cover")
                local path=assert(worker())
                fetches[#fetches+1]=function() done({ok=true,value=path}) end
                return true
            end}
    end},
    Http={new=function(_,store) return store end},
    Library={new=function(_,_,store) return {
        cache_cover=function(_,item,opts)
            assert(store.covers_dir=="/covers" and opts.persist_index==false)
            return store.covers_dir.."/"..item.bookId..".jpg"
        end,
    } end},
})
function cover_host:_home_preferences() return {} end
function cover_host:_home_lockscreen_sources(book) return cache[book.bookId] and {cache[book.bookId]} or {} end
function cover_host:_cover_retry_allowed() return true end
function cover_host:is_online() return network end
function cover_host:_reader_background_idle() return is_idle end
function cover_host:_cover_retry_succeeded() end
function cover_host:_remember_cover_path(id,path) cache[id]=path end
function cover_host:_home_update_lockscreen_session(book) shown_cover=book end
local function request(id,chapter)
    cover_host:_schedule_online_reader_cover({bookId=id,cover="https://covers.example/image.jpg"},
        {file="/online/"..id.."/"..chapter..".epub"})
end
request("a",1)
request("a",1)
assert(#todo==1 and #fetches==0)
is_idle=false
scheduled()
assert(#fetches==0 and #todo==1)
is_idle=true
scheduled()
assert(#fetches==1)
session.reader_session_book_id="b"
session.reader_session_file="/online/b/2.epub"
request("b",2)
assert(cancelled==1)
scheduled()
fetches[1]()
assert(not shown_cover and not cache.a)
session.reader_session_file="/online/b/3.epub"
fetches[2]()
assert(cache.b=="/covers/b.jpg" and shown_cover.file==session.reader_session_file)
request("b",4)
assert(#todo==0 and #fetches==2)
network=false
session.reader_session_book_id="c"
request("c",1)
scheduled()
assert(#fetches==2 and not session.online_cover_work)

local defs={search={},annotations={},comments={},toc={},edge_guard={}}
local mode,asked="original",nil
local uid="7"
local profile={chapters={{chapter_uid="8",blocks=2}}}
local toolbar={
    ui={document={}},
    _reader_toolbar_title=function() return "Reader" end,
    _reader_toolbar_header=function() return {} end,
    _reader_quick_definitions=function() return defs end,
    _reader_session_is_weread=function() return true end,
    _reader_translation_candidate=function() return true end,
    _reader_translation_mode=function() return mode end,
    _reader_translation_profile=function() return profile end,
    _reader_translation_current_uid=function() return uid end,
    _reader_typography_pending_value=function() return nil end,
    _reader_is_reflowable=function() return false end,
    _reader_night_enabled=function() return false end,
    _orientation_icon_key=function() return "orientation" end,
}
local first=assert(main:find("function Plugin:_reader_chinese_simplified(",1,true))
local last=assert(main:find("function Plugin:_install_marks_getCssText_wrapper(",first,true))
local translation_env=setmetatable({Plugin=toolbar},{__index=_G})
setfenv(assert(loadstring(main:sub(first,last-1))),translation_env)()
local request=toolbar._request_reader_translation_mode
toolbar._request_reader_translation_mode=function(_,want,_,batch,apply_ready)
    assert(batch==1 and apply_ready==true)
    asked=want
end
local paid=true
function toolbar:is_online() return true end
function toolbar:_interactive_network_context() return {} end
function toolbar:_interactive_network_context_valid() return true end
function toolbar:_show_reader_external_translation() asked="external";return true end
function toolbar:_reader_excerpt_job(label,_,callback)
    assert(label=="weread-translation-membership")
    callback({ok=true,value={paid=paid}})
    return true
end
function toolbar:toast() end
translation_env.reader_close_active=function() return false end
method(toolbar,"_reader_quick_panel_options",{Device={hasFrontlight=function() return false end,
    hasNaturalLight=function() return false end},Orientation={is_session_locked=function() return false end}})
local actions=toolbar:_reader_quick_panel_options().actions
local quick=actions[#actions]
local chinese=actions[#actions-1]
assert(chinese.key=="chinese" and chinese.label=="简繁" and not chinese.active)
assert(quick.key=="translation" and quick.label=="双语" and not quick.active)
quick.callback()
assert(asked=="bilingual")
paid=false
quick.callback()
assert(asked=="external")
paid=true
mode="bilingual"
quick.callback()
assert(asked=="bilingual")
uid="8"
assert(toolbar:_reader_bilingual_active())
quick.callback()
assert(asked=="original")

toolbar._reader_session_is_weread=function() return false end
toolbar._reader_translation_candidate=function() return false end
toolbar._local_comment_path=function() return nil end
toolbar._reader_offline_chinese_path=function() return "local.txt" end
package.loaded["miuread.offline_chinese"]={view=function(path)
    assert(path=="local.txt")
    return {mode="s2t"}
end}
toolbar._toggle_reader_offline_chinese=function(_,restore)
    asked=restore and "restore" or "switch"
end
actions=toolbar:_reader_quick_panel_options().actions
local local_chinese=actions[#actions]
assert(local_chinese.key=="chinese" and local_chinese.active)
local_chinese.callback()
assert(asked=="switch")
local_chinese.hold_callback()
assert(asked=="restore")
toolbar._reader_session_is_weread=function() return true end
toolbar._reader_translation_candidate=function() return true end

local display="original"
local settings={
    readSetting=function() return display end,
    saveSetting=function(_,key,value) assert(key=="miuread_translation_mode");display=value end,
}
toolbar.ui.doc_settings=settings
toolbar._reader_translation_current_uid=function()
    return uid,{book={book_id="1"},record={},variant="clean"}
end
toolbar._request_reader_translation_mode=request
local pending_path,apply_result,started,applied,downloaded="pending.epub",true,false,0,0
local record={file="book.epub",chapter_uid="7",pending_file=pending_path,pending_install=true,chapter_map={{uid="7"}}}
toolbar._reader_translation_record=function() return record end
toolbar._apply_reader_translation_update=function()
    assert(display=="bilingual")
    applied=applied+1
    return apply_result
end
toolbar._reader_queue_typography=function() error("no installed translations were expected") end
toolbar.store={save_chapter_variant=function(_,book,chapter,kind,updated)
    assert(book=="1" and chapter=="7" and kind=="clean" and updated.translation_mode=="bilingual")
end}
toolbar.download=function()
    downloaded=downloaded+1
    return started
end
toolbar.info=function() end
translation_env.U={file_exists=function(path) return path==pending_path end,copy=function(row)
    local out={}
    for key,value in pairs(row) do out[key]=value end
    return out
end}
translation_env.BookIntegrity={repair_options=function() return {} end}
local Translation=require("miuread.translation")
local original_inspect=Translation.inspect
local staged={book_id="1",chapters={{chapter_uid="7",blocks=1}}}
Translation.inspect=function(path) assert(path==pending_path);return staged end
uid="7"
assert(toolbar:_request_reader_translation_mode("bilingual",false,1,true) and applied==1 and downloaded==0 and display=="bilingual")
display="original"
apply_result=false
assert(not toolbar:_request_reader_translation_mode("bilingual",false,1,true) and applied==2 and display=="original")
staged.book_id="another"
assert(not toolbar:_request_reader_translation_mode("bilingual",false,1,true) and applied==2 and downloaded==0 and display=="original")
record.pending_install=nil
assert(not toolbar:_request_reader_translation_mode("bilingual",false,1,true) and display=="original")
started=true
assert(toolbar:_request_reader_translation_mode("bilingual",false,1,true) and display=="bilingual" and downloaded==2)
Translation.inspect=original_inspect

local html=[[
<html><body data-miuread-chapter="7">
    <p id="pair" class="wr-traditional"><span>閱讀這一段</span></p>
    <p id="pair" class="wr-simplified"><span>阅读这一段</span></p>
    <p class="wr-traditional">未提供簡體</p>
    <p class="wr-simplified"> </p>
    <p class="wr-simplified">孤立簡體</p>
    <p id="english">Original text</p>
    <p id="english" class="wr-translation">原文</p>
</body></html>
]]
local chapter=assert(Translation.analyze(html,"7",1))
assert(chapter.blocks==1 and #chapter.pairs==1 and #chapter.chinese_pairs==1)
local structure=assert(Translation.analyze(html,"7",1,true))
local original_paths={}
for _,node in ipairs(structure.original_nodes) do original_paths[node.path]=true end
assert(original_paths["/body/p[2]/span[1]"] and not original_paths["/body/p[7]"])
local paired={chapters={chapter}}
local simplify_css=assert(Translation.chinese_css(paired,true))
assert(simplify_css:find("p:nth-of-type(1).wr-traditional { display: none",1,true))
assert(simplify_css:find("p:nth-of-type(2).wr-simplified { display: block",1,true))
assert(not simplify_css:find("p:nth-of-type(3)",1,true) and not simplify_css:find("#pair",1,true))
assert(not assert(Translation.chinese_css(paired,false)):find(".wr-traditional",1,true))
local complete=assert(Translation.analyze([[
<html><body data-miuread-chapter="7">
    <p class="wr-traditional">第一段繁體</p><p class="wr-simplified">第一段简体</p>
    <p class="wr-traditional">第二段繁體</p><p class="wr-simplified">第二段简体</p>
</body></html>
]],"7",1))
assert(complete.chinese_complete and #complete.chinese_pairs==2)
local compact=assert(Translation.chinese_css({chapters={complete}},true))
local _,rule_count=compact:gsub("display:","")
assert(rule_count==3 and not compact:find("nth-of-type",1,true))
local exact,paragraph=Translation.remap_chinese_xpointer({chapters={complete}},"/body/DocFragment[1]/body/p[1]/text().3",true)
assert(exact=="/body/DocFragment[1]/body/p[2]/text().3" and paragraph=="/body/DocFragment[1]/body/p[2]")
assert(Translation.remap_chinese_xpointer({chapters={complete}},"/body/DocFragment[1]/body/p[2]/text()[1].4",false)
    =="/body/DocFragment[1]/body/p[1]/text()[1].4")
assert(Translation.remap_chinese_xpointer({chapters={complete}},"/body/DocFragment[1]/body/p[1]/text().100",true)==paragraph)
local uneven=assert(Translation.analyze([[
<html><body data-miuread-chapter="7">
    <p class="wr-traditional">傳統 版本</p><p class="wr-simplified">传统版 本</p>
    <p class="wr-traditional">繁體文字</p><p class="wr-simplified">简体</p>
</body></html>
]],"7",1))
assert(not uneven.chinese_pairs[1].offset_limit and not uneven.chinese_pairs[2].offset_limit)
local original="/body/DocFragment[1]/body/p[1]/span[1]/text().3"
local converted="/body/DocFragment[1]/body/p[2]/span[1]/text().2"
assert(Translation.remap_chinese_xpointer(paired,original,true)=="/body/DocFragment[1]/body/p[2]")
assert(Translation.remap_chinese_xpointer(paired,converted,false)=="/body/DocFragment[1]/body/p[1]")
assert(not Translation.has_chinese_pair(paired,"8"))
assert(not Translation.remap_chinese_xpointer(paired,original:gsub("Fragment%[1%]","Fragment[2]"),true))

local simplified,refresh_fail=nil,false
local events={}
local function settings_value(_,key)
    assert(key=="miuread_chinese_simplified")
    return simplified
end
toolbar.ui.doc_settings={readSetting=settings_value,saveSetting=function(_,key,value)
    assert(key=="miuread_chinese_simplified");simplified=value
end}
toolbar.ui.styletweak={}
toolbar.ui.rolling={xpointer=original}
toolbar.ui.document.isXPointerInDocument=function() return true end
toolbar.ui.handleEvent=function(_,event)
    if refresh_fail then error("stylesheet did not load") end
    events[#events+1]=event
end
toolbar._install_marks_getCssText_wrapper=function() return true end
local reader_chinese_profile=toolbar._reader_chinese_profile
toolbar._reader_chinese_profile=function() return paired end
toolbar.toast=function() end
translation_env.Event={new=function(_,name,arg) return {name=name,arg=arg} end}
translation_env.logger={warn=function() end}
chinese.callback()
assert(simplified and events[1].name=="ApplyStyleSheet" and events[2].arg=="/body/DocFragment[1]/body/p[2]")
toolbar.ui.rolling.xpointer=converted
assert(toolbar:_toggle_reader_chinese() and simplified==false and events[4].arg=="/body/DocFragment[1]/body/p[1]")
refresh_fail=true
assert(toolbar:_toggle_reader_chinese()==false and simplified==false)
uid="8"
local chinese_preview=0
toolbar._show_reader_chinese_excerpt=function() chinese_preview=chinese_preview+1;return true end
assert(toolbar:_toggle_reader_chinese()==true and simplified==false and chinese_preview==1)
uid="7"
refresh_fail=false
toolbar._reader_chinese_profile=function() return {chapters={complete}} end
toolbar.ui.rolling.xpointer="/body/DocFragment[1]/body/p[1]/text().3"
toolbar.ui.document.isXPointerInDocument=function(_,xp) return not xp:find("text()",1,true) end
assert(toolbar:_toggle_reader_chinese() and simplified==true)
assert(events[#events].name=="GotoXPointer" and events[#events].arg==paragraph)

if arg and arg[1] then
    local util=require("miuread.util")
    util.xml=function(s) return (tostring(s or ""):gsub("&","&amp;"):gsub("<","&lt;"):gsub(">","&gt;"):gsub('"',"&quot;")) end
    util.id_name=tostring
    util.mkdir=function(path) assert(path==arg[1]) end
    local book_meta={book_id="test-7",chapters={}}
    local book_chapters={}
    local json_fixture
    local cached_json
    package.loaded["miuread.json"]={
        encode=function(data)
            if data==book_meta then
                local rows={}
                for _,chapter in ipairs(data.chapters) do
                    rows[#rows+1]=string.format('{"uid":"%s"}',chapter.uid)
                end
                json_fixture='{"book_id":"test-7","chapters":['..table.concat(rows,",")..']}'
                return json_fixture
            end
            cached_json=data
            return "chinese_profile"
        end,
        decode=function(data)
            if data==json_fixture then return book_meta end
            assert(data=="chinese_profile")
            return cached_json
        end,
    }
    local path=arg[1].."/native-chinese.epub"
    local body=assert(html:match("<body[^>]*>(.-)</body>"))
    for index=1,12 do
        local chapter_uid=tostring(index+6)
        book_chapters[index]={uid=chapter_uid,title="测试",body=body}
        book_meta.chapters[index]={uid=chapter_uid}
    end
    require("miuread.epub").build(path,{bookId="test-7",title="简繁测试"},book_chapters,nil,{},nil,book_meta)
    local before=assert(require("miuread.digests").sha256_file(path))

    toolbar._reader_chinese_profile=reader_chinese_profile
    toolbar._current_document_path=function() return path end
    toolbar.store={temp_dir=arg[1]}
    local modified=10
    translation_env.lfs=require("libs/libkoreader-lfs")
    translation_env.lfs.attributes=function() return {size=123,modification=modified} end
    util.read_file=function(filename)
        local file=io.open(filename,"rb")
        if not file then return nil end
        local content=file:read("*a")
        file:close()
        return content
    end
    util.atomic_write=function(filename,content)
        local file=assert(io.open(filename,"wb"))
        assert(file:write(content)); assert(file:close())
        return true
    end
    local task,callback
    toolbar._reader_chinese_profile_worker={
        busy=function() return task~=nil end,
        run=function(_,label,work,done)
            assert(label=="reader-chinese-profile" and not task)
            task,callback=work,done
            return true
        end,
    }
    local opens,open=0,io.open
    io.open=function(filename,...)
        if filename==path then opens=opens+1 end
        return open(filename,...)
    end
    assert(not toolbar:_reader_chinese_css() and opens==0)
    assert(toolbar:_toggle_reader_chinese() and simplified==true and opens==0 and task)
    local prepared=task()
    task=nil
    callback({ok=true,value=prepared})
    assert(simplified==false and opens==4 and #prepared.chapters==12)
    assert(toolbar:_reader_chinese_css():find("wr%-simplified"))
    assert(toolbar._reader_chinese_cache.file:match("/chinese%-display%-%x+%.json$"))
    method(toolbar,"_install_marks_getCssText_wrapper",{})
    toolbar._annotation_mark_hide_css=function() return nil end
    toolbar._reader_translation_css=function() return nil end
    toolbar.ui.styletweak={getCssText=function() return "/* existing CSS */" end}
    assert(toolbar:_install_marks_getCssText_wrapper(toolbar.ui.styletweak))
    mode="original"
    local css=toolbar.ui.styletweak:getCssText()
    assert(css:find(".wr-translation { display: none !important; }",1,true))
    assert(css:find(".wr-simplified { display: none !important; }",1,true))
    mode="bilingual"
    assert(not toolbar.ui.styletweak:getCssText():find(".wr-translation",1,true))

    toolbar.ui.document={}
    toolbar._reader_chinese_cache=nil
    assert(toolbar:_reader_chinese_css():find("wr%-simplified") and opens==4)
    cached_json.profile={chapters={false}}
    toolbar._reader_chinese_cache=nil
    assert(toolbar:_reader_chinese_css()==nil and opens==4)
    modified=11
    assert(not toolbar:_reader_chinese_css() and opens==4)
    toolbar:_restore_reader_chinese()
    assert(task and opens==4)
    local rebuilt=task()
    task=nil
    toolbar.ui.document={}
    events={}
    callback({ok=true,value=rebuilt})
    assert(#events==0 and opens==8)
    io.open=open
    assert(require("miuread.digests").sha256_file(path)==before)
end
print("Local shelf, online cover and translation display paths passed")
