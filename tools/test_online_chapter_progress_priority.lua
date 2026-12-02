-- Exercise the real directory selection, automatic read and late-jump guards.
local file=assert(io.open("miuread.koplugin/main.lua","rb"))
local source=file:read("*a")
file:close()
local callbacks,toast_closed={},nil
local plugin={}
local function copy(value)
    local result={}
    for k,v in pairs(value) do result[k]=v end
    return result
end
local env=setmetatable({
    Plugin=plugin,HOME_SESSION={reader_session_generation=3},U={copy=copy},Config={},
    normalized_reader_file=function(path) return path end,
    monotonic_wall_time=function() return 1 end,
    reader_close_active=function() return false end,
    StatusToast={close=function(toast) toast_closed=toast end},
    UIManager={scheduleIn=function(_,_,fn) callbacks[#callbacks+1]=fn end,
        unschedule=function() end},
    logger={info=function() end,warn=function() end},
    require=function(name)
        assert(name=="miuread.online_cache")
        return {reusable=function(record) return record~=nil end}
    end,
},{__index=_G})
local function load_methods(first,last)
    local start=assert(source:find(first,1,true))
    local stop=assert(source:find(last,start+#first,true))
    setfenv(assert(loadstring(source:sub(start,stop-1))),env)()
end
load_methods("function Plugin:_open_online_toc_chapter","function Plugin:_show_online_reader_toc")
load_methods("function Plugin:_open_next_single_chapter","function Plugin:_toggle_chapter_continuous")
load_methods("function Plugin:_finish_auto_position_check","function Plugin:_position_resolution_context")
load_methods("function Plugin:ensure_read_report_progress","function Plugin:manual_sync")
load_methods("function Plugin:_use_remote_position","function Plugin:on_remote_source_conflict")

local function reader(saved_position,use_cache)
    local book={book_id="101",title="Book"}
    local view={book_id=book.book_id,book=book,path="43.epub",current_uid="43"}
    local marker={}
    local h=setmetatable({ui={document={file=view.path}},writes=0,notices=0},{__index=plugin})
    h.store={chapter_variant=function(_,id,uid)
        assert(id==book.book_id and uid=="47")
        if use_cache then return {file="47.epub"} end
    end,hidden_prefetch_record=function() end}
    h.sync={
        record=function() return {book=book,record={}} end,
        local_ratio=function() return .1 end,
        begin_progress_sync=function() end,
        end_progress_sync=function() h.ended=true end,
        remote=function(_,id,cb,opts)
            assert(id==book.book_id)
            h.remote,h.remote_current=cb,opts.is_current
            return true
        end,
        resolve_local_progress=function(_,cb,opts)
            h.local_callback,h.local_stage=cb,opts.on_stage
            return true
        end,
    }
    function h:_position_resolution_context() return {open_local_position=saved_position} end
    function h:_set_progress_write_fence(id,reason) self._progress_write_fences={[id]={reason=reason}} end
    function h:_clear_progress_write_fence(id) self._progress_write_fences[id]=nil end
    function h:_reader_current_page() return 9 end
    function h:_current_document_path() return self.ui.document.file end
    function h:_save_progress_state() self.writes=self.writes+1 end
    function h:_sync_notice() self.notices=self.notices+1; return true,marker end
    function h:_switch_single_chapter_file(path,id,uid)
        assert(path=="47.epub" and id==book.book_id and uid=="47")
        self.cached=true
        return true
    end
    function h:download(selected,options,open_after)
        assert(selected==book and options.chapter_continuous_open and options.chapter_uid=="47" and open_after)
        self.download_requested=true
        return true
    end
    function h:on_remote_progress() error("superseded response tried to apply a cloud position") end
    return h,view,marker
end

-- A fresh download yields immediately to the chosen chapter. The stale
-- success, failure and delayed timer must have no effects on the UI.
local h,view,marker=reader({chapter_uid="43",canonical_offset=2649})
assert(h:ensure_read_report_progress("reader_ready",true))
assert(h.remote_current() and h.writes==1 and h.notices==1)
assert(h:_open_online_toc_chapter(view,"47") and h.download_requested)
assert(h.ended and not h.remote_current() and toast_closed==marker)
assert(not h._progress_write_fences[view.book_id])
h.remote({chapter_uid="43",offset=2649})
h.remote(nil,"network failed")
callbacks[1]()
assert(h.writes==1 and h.notices==1)
assert(not h:ensure_read_report_progress("reader_ready",true))
h.ui.document={file="47.epub"}
assert(h:ensure_read_report_progress("reader_ready",true))
assert(h.remote_current())

-- A cached chapter follows the same priority even while local mapping runs.
h,view=reader(nil,true)
assert(h:ensure_read_report_progress("reader_ready",true))
assert(h:_open_online_toc_chapter(view,"47") and h.cached)
h.local_stage("mapping_preparing")
h.local_callback({chapter_uid="43",progress=10})
h.local_callback(nil,"worker failed")
assert(not h.remote and h.writes==0 and h.notices==1)

-- The already-cached continuation from EndOfBook uses the same guard.
h,view=reader({chapter_uid="43",canonical_offset=2649},true)
function h:_chapter_prefetch_context()
    return {book_id=view.book_id,next_uid="47",existing={file="47.epub"}}
end
assert(h:ensure_read_report_progress("reader_ready",true))
assert(h:_open_next_single_chapter({source="end_of_book"}))
assert(h.cached and not h.remote_current())

-- If a cloud move was already being verified, guard the late completion
-- before it can schedule correction, rollback or change the upload fence.
local valid,resolve,applied=true,nil,0
h,view=reader(nil)
function h:_pending_progress_for_remote() return nil,true,{} end
function h:_clear_progress_resolution() end
function h.sync:jump_cached_remote_position() return true end
function h.sync:resolve_local_progress(cb) resolve=cb; return true end
local start=#callbacks
assert(h:_use_remote_position(view.book_id,10,{chapter_uid="43",offset=2649},{
    automatic=true,is_current=function() return valid end,
    callback=function() applied=applied+1 end,
}))
callbacks[start+1]()
assert(resolve)
valid=false
resolve(nil,"mapping failed")
assert(applied==0 and h.writes==0)
callbacks[start+1]()
assert(applied==0)
