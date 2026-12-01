local logger={info=function() end,warn=function() end}
package.path="miuread.koplugin/?.lua;"..package.path
package.loaded.logger=logger
local MenuAdapter=require("miuread.plugin_menu_adapter")

local main=assert(io.open("miuread.koplugin/main.lua","rb"))
local source=main:read("*a")
main:close()

local Plugin={}
local scheduled,last_dialog={},nil
local UIManager={
    scheduleIn=function(_,_,callback) scheduled[#scheduled+1]=callback end,
    show=function(_,dialog) last_dialog=dialog end,
}
local env=setmetatable({
    Plugin=Plugin, UIManager=UIManager, logger=logger,
    ConfirmBox={new=function(_,dialog) return dialog end},
},{__index=_G})
local function extract(first,last,tail)
    local from=assert(source:find(first,1,true))
    local to=assert(source:find(last,from+1,true))
    return setfenv(assert(loadstring(source:sub(from,to-1)..(tail or ""))),env)()
end
extract("function Plugin:_home_native_lockscreen_style","local LARGE_SHELF_GROUP_HINT_THRESHOLD")
env.lockscreen_provider_valid=extract("local function lockscreen_provider_valid","local function setting_snapshot_item",
    "return lockscreen_provider_valid")
extract("function Plugin:_dashwallpaper_apply_index","function Plugin:_dashwallpaper_refresh")
extract("function Plugin:_set_lockscreen_pending_provider","function Plugin:_lockscreen_repo_matches_provider")

local home={lockscreen_provider="native",lockscreen_recent=true,lockscreen_style="fit"}
local ink_installed,ink_loaded,dash_ready,network_ok=false,false,false,false
local native_section,notices,saves,refreshes=nil,0,0,0
local dash={walls={{name="天气"},{name="资讯"}},downloadAndSave=function() return network_ok end}
function Plugin:_home_preferences() return home,{} end
function Plugin:_save_home_preferences() saves=saves+1; return true end
function Plugin:_home_update_lockscreen_session() end
function Plugin:_show_native_koreader_menu(section) native_section=section end
function Plugin:_lockscreen_external_supported() return true end
function Plugin:_inkstain_status() return {loaded=ink_loaded,installed=ink_installed} end
function Plugin:_inkstain_instance() return ink_loaded and {} or nil end
function Plugin:_inkstain_available() return ink_installed end
function Plugin:_inkstain_enable() return true end
function Plugin:_inkstain_disable() return true end
function Plugin:_dashwallpaper_instance() return dash_ready and dash or nil end
function Plugin:_dashwallpaper_available() return dash_ready end
function Plugin:_dashwallpaper_status() return {loaded=dash_ready,installed=dash_ready} end
function Plugin:_dashwallpaper_source_label() return (dash.walls[dash.auto_index or 1]).name end
function Plugin:_dashwallpaper_output_path() return "fixture.png" end
function Plugin:_dashwallpaper_png_valid(path) return path=="fixture.png" end
function Plugin:_activate_dashwallpaper_file(_,index)
    home.lockscreen_provider="dashwallpaper"
    home.lockscreen_pending_provider=""
    dash.auto_index=index
    return true
end
function Plugin:_push_miuread_menu(_,rows) self.picker=rows; return true end
function Plugin:_refresh_miuread_menu() refreshes=refreshes+1 end
function Plugin:_lockscreen_restore_native_snapshot() end
function Plugin:status_toast() end
function Plugin:info() notices=notices+1 end

-- Re-render the same menu table to catch stale visibility, selection and labels.
local settings=Plugin:home_lockscreen_settings_menu()
local function rows()
    local result,checked={},0
    for _,item in ipairs(MenuAdapter.rows(Plugin,settings,{prefix_checked=false})) do
        result[item.label]=item
        if item.radio and item.checked then checked=checked+1 end
    end
    assert(checked==1,"one wallpaper source must be selected")
    return result
end

local menu=rows()
assert(menu["书籍封面"].checked and menu["封面样式"].value=="完整")
assert(not menu["锁屏来源"] and not menu["打开 KOReader 休眠设置"] and not menu["刷新壁纸"])
menu["跟随 KOReader"].callback()
assert(not native_section and saves==1,"choosing system lockscreen must not open or save twice")
menu=rows()
assert(menu["跟随 KOReader"].checked and not menu["封面样式"])
menu["打开 KOReader 休眠设置"].callback()
assert(native_section=="screensaver")
menu["书籍封面"].callback()
assert(rows()["封面样式"].value=="完整")

-- Dismissing install keeps the selected source; an installed plugin can wait
-- for restart, but explicitly choosing another source cancels that intent.
menu=rows()
assert(menu["墨痕壁纸"].value=="未安装")
menu["墨痕壁纸"].callback()
assert(last_dialog.ok_text=="安装并使用" and rows()["书籍封面"].checked)
assert(not home.lockscreen_pending_provider or home.lockscreen_pending_provider=="")
ink_installed=true
menu["墨痕壁纸"].callback()
assert(last_dialog.ok_text=="现在重启" and rows()["墨痕壁纸"].value=="待重启")
assert(rows()["书籍封面"].checked)
rows()["跟随 KOReader"].callback()
assert(home.lockscreen_pending_provider=="" and rows()["跟随 KOReader"].checked)

ink_loaded=true
rows()["墨痕壁纸"].callback()
assert(rows()["墨痕壁纸"].checked and rows()["刷新壁纸"] and not rows()["封面样式"])

-- The Dash picker is a child of settings. A failed download leaves previous
-- source and look intact, and only a successful switch updates the controls.
dash_ready=true
rows()["DashWallpaper 看板壁纸"].callback()
assert(Plugin.picker and rows()["墨痕壁纸"].checked)
Plugin.picker[2].callback()
assert(rows()["墨痕壁纸"].checked)
table.remove(scheduled,1)()
assert(notices==1 and rows()["墨痕壁纸"].checked and refreshes==0 and not dash.auto_index)
network_ok=true
Plugin.picker[2].callback()
table.remove(scheduled,1)()
menu=rows()
assert(menu["DashWallpaper 看板壁纸"].checked and menu["选择看板"].value=="资讯")
assert(menu["更新壁纸"] and menu["看板设置"] and not menu["刷新壁纸"])
assert(Plugin.picker[2].checked_func() and refreshes==1)

-- A queued update cannot switch back after the user chose another source.
Plugin.picker[1].callback()
rows()["书籍封面"].callback()
table.remove(scheduled,1)()
assert(rows()["书籍封面"].checked and dash.auto_index==2 and refreshes==1)
