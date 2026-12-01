local Reading={}

function Reading.preload_enabled(prefs)
    return (prefs.sync or {}).comment_auto_preload~=false
end

local function uid(row)
    return tostring(row and (row.chapterUid or row.uid or row.chapter_uid) or "")
end

function Reading.next_uid(rows,current)
    local found=false
    for _,row in ipairs(rows or {}) do
        local id=uid(row)
        if not row.structural and id~="" then
            if found and id~=current then return id end
            if id==current then found=true end
        end
    end
end

-- Whole-book comments follow the rendered chapter boundary, not the
-- document-wide percentage used as an approximate reading progress.
function Reading.chapter(ui,record,page,xpointer)
    local document=ui and ui.document
    if not document or not record then return end
    local current=tostring(record.chapter_uid or "")
    if current~="" and record.partial_range~=true then
        return current,1,nil
    end
    if not page then return end
    local toc=ui.toc
    if not (toc and toc.getTocIndexByPage and type(toc.toc)=="table") then return end
    local map=record.chapter_map or {}
    local entries=toc.toc
    if #map~=#entries then return end
    local ok,index=pcall(toc.getTocIndexByPage,toc,xpointer or page)
    if not ok or not map[index] or map[index].structural then return end
    local entry=entries[index]
    local start=tonumber(entry.page or entry.pageno)
    local next_entry=entries[index+1]
    local next_page=next_entry and tonumber(next_entry.page or next_entry.pageno)
    if not start or page<start or (next_entry and not next_page)
        or (next_page and (next_page<start or page>next_page)) then return end
    if uid(map[index])~="" then return uid(map[index]),start,next_page end
end

-- A jump (including restoring mid-chapter) starts a new consecutive run.
-- The caller binds a verified chapter boundary after layout has settled.
function Reading.observe(state,page,forward)
    if page==state.page then return end
    local previous=state.page
    state.page=page
    if not forward or not previous or page~=previous+1 then
        state.first=page
        return
    end
    local chapter=state.chapter
    if chapter and chapter.next_page and previous<chapter.next_page and page==chapter.next_page
        and state.first<=chapter.start then return chapter end
end

function Reading.bind(state,book_id,chapter_uid,start,next_page)
    state.chapter=chapter_uid and {book_id=book_id,uid=chapter_uid,start=start,next_page=next_page} or nil
end

function Reading.at_end(state,total)
    local chapter=state and state.chapter
    if total and chapter and not chapter.next_page and state.page==total
        and state.first and state.first<=chapter.start then return chapter end
end

return Reading
