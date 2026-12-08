-- ui/panels.lua
-- Secondary panels with YouTube-like transparency & balanced typography:
-- 1. Full Playlist & Chapters Drawer (with file/folder pickers, reorder, remove, shuffle, repeat, session save/restore)
-- 2. Stats for Nerds floating telemetry card (I)
-- 3. Keyboard Shortcuts Hints modal (?)

local utils = require "lib/utils"
local ass_lib = require "lib/ass"
local dialogs = require "lib/dialogs"
local playlist_mgr = require "lib/playlist_mgr"

local M = {
    drawer_open = false,
    drawer_tab = "playlist", -- "playlist" | "chapters"
    drawer_anim = 0,
    drawer_scroll = 0,
    drawer_rect = nil,
    shortcuts_rect = nil,
    tab_rects = {},
    toolbar_rects = {},
    item_rects = {},
    row_action_rects = {}, -- { { idx0, up_rect, down_rect, rm_rect } }
    close_rect = nil,
    hovered_idx = nil,
    hovered_action = nil,
    max_visible = 7,

    stats_open = false,
    shortcuts_open = false,
}

function M.toggle_drawer(tab)
    if M.drawer_open and (not tab or M.drawer_tab == tab) then
        M.drawer_open = false
    else
        M.drawer_open = true
        M.drawer_tab = tab or M.drawer_tab
        M.drawer_scroll = 0
        M.hovered_idx = nil
    end
end

function M.close_drawer()
    M.drawer_open = false
    M.hovered_idx = nil
    M.hovered_action = nil
end

function M.toggle_stats()
    M.stats_open = not M.stats_open
end

function M.toggle_shortcuts()
    M.shortcuts_open = not M.shortcuts_open
end

function M.any_modal_open()
    return M.drawer_open or M.shortcuts_open
end

function M.hit_any(state)
    local mx, my = state.mouse_x, state.mouse_y
    if M.shortcuts_open and M.shortcuts_rect and utils.point_in_rect(mx, my, M.shortcuts_rect) then
        return true
    end
    if M.drawer_open and M.drawer_rect and utils.point_in_rect(mx, my, M.drawer_rect) then
        return true
    end
    return false
end

function M.close_modals()
    M.drawer_open = false
    M.shortcuts_open = false
end

local function get_toolbar_actions(state)
    local loop_pl = mp.get_property("loop-playlist", "no") ~= "no"
    return {
        {
            id = "add_files",
            label = "+ Files",
            tip = "Add videos to playlist",
            active = false,
            action = function()
                dialogs.pick_video_files(true, playlist_mgr.get_current_dir(), state, function(paths)
                    if paths then playlist_mgr.load_files(paths, true, state) end
                end)
            end,
        },
        {
            id = "open_folder",
            label = "+ Folder",
            tip = "Open video folder",
            active = false,
            action = function()
                dialogs.pick_folder({title = "Open Video Folder", initial_dir = playlist_mgr.get_current_dir()}, state, function(dir)
                    if dir then playlist_mgr.load_folder(dir, false, state) end
                end)
            end,
        },
        {
            id = "shuffle",
            label = "Shuffle",
            active = playlist_mgr.shuffled,
            action = function() playlist_mgr.toggle_shuffle(state) end,
        },
        {
            id = "repeat",
            label = "Repeat",
            active = loop_pl,
            action = function()
                mp.commandv("cycle-values", "loop-playlist", "inf", "no")
                local now_on = mp.get_property("loop-playlist", "no") ~= "no"
                if state.trigger_pill_toast then
                    state.trigger_pill_toast(now_on and "Playlist repeat: On" or "Playlist repeat: Off", "loop")
                end
            end,
        },
        {
            id = "save",
            label = "Save",
            active = false,
            action = function() playlist_mgr.save_session(state) end,
        },
        {
            id = "restore",
            label = "Restore",
            active = false,
            action = function() playlist_mgr.restore_session(state) end,
        },
        {
            id = "clear",
            label = "Clear",
            active = false,
            action = function() playlist_mgr.clear_playlist(state) end,
        },
    }
end

local function get_drawer_items(state)
    if M.drawer_tab == "chapters" then
        local out = {}
        for i, ch in ipairs(state.chapters or {}) do
            local next_t = state.chapters[i + 1] and state.chapters[i + 1].time or (state.duration or math.huge)
            local active = (state.time_pos or 0) >= (ch.time or 0) and (state.time_pos or 0) < next_t
            table.insert(out, {
                index = i,
                title = (ch.title and ch.title ~= "") and ch.title or ("Chapter " .. i),
                meta = utils.format_time(ch.time or 0, state.duration),
                active = active,
                action = function()
                    mp.commandv("seek", ch.time or 0, "absolute+exact")
                end,
            })
        end
        return out
    else
        local out = {}
        for i, item in ipairs(state.playlist or {}) do
            local name = item.title
            if not name or name == "" then
                name = (item.filename or ("Item " .. i)):match("([^/\\]+)$") or item.filename
            end
            local dur = item.current and state.duration or playlist_mgr.get_duration(item.filename)
            local meta
            if item.current then
                meta = (dur and dur > 0) and ("Playing • " .. utils.format_time(dur, dur)) or "Playing"
            elseif dur and dur > 0 then
                meta = utils.format_time(dur, dur)
            else
                local ext = (item.filename or ""):match("%.([^%.]+)$")
                meta = ext and ext:upper() or tostring(i)
            end
            table.insert(out, {
                index = i,
                idx0 = i - 1,
                title = string.format("%d. %s", i, name),
                meta = meta,
                active = item.current or false,
                action = function()
                    mp.set_property_number("playlist-pos", i - 1)
                end,
            })
        end
        return out
    end
end

function M.on_mouse_down(state)
    local mx, my = state.mouse_x, state.mouse_y
    if M.shortcuts_open then
        M.shortcuts_open = false
        return true
    end
    if not M.drawer_open then return false end
    if not M.drawer_rect or not utils.point_in_rect(mx, my, M.drawer_rect) then
        M.close_drawer()
        return true
    end
    if M.close_rect and utils.point_in_rect(mx, my, M.close_rect) then
        M.close_drawer()
        return true
    end
    for tab_id, rect in pairs(M.tab_rects) do
        if utils.point_in_rect(mx, my, rect) then
            M.drawer_tab = tab_id
            M.drawer_scroll = 0
            M.hovered_idx = nil
            return true
        end
    end
    if M.drawer_tab == "playlist" then
        for _, tb in ipairs(M.toolbar_rects) do
            if utils.point_in_rect(mx, my, tb.rect) then
                tb.action()
                return true
            end
        end
        for _, act in ipairs(M.row_action_rects) do
            if act.up and utils.point_in_rect(mx, my, act.up) then
                playlist_mgr.move_index(act.idx0, act.idx0 - 1)
                return true
            elseif act.down and utils.point_in_rect(mx, my, act.down) then
                playlist_mgr.move_index(act.idx0, act.idx0 + 1)
                return true
            elseif act.rm and utils.point_in_rect(mx, my, act.rm) then
                playlist_mgr.remove_index(act.idx0)
                return true
            end
        end
    end
    local items = get_drawer_items(state)
    for _, ir in ipairs(M.item_rects) do
        if utils.point_in_rect(mx, my, ir.rect) and items[ir.idx] then
            items[ir.idx].action()
            return true
        end
    end
    return true
end

function M.on_wheel(state, delta)
    if not M.drawer_open or not M.drawer_rect then return false end
    if not utils.point_in_rect(state.mouse_x, state.mouse_y, M.drawer_rect) then
        return false
    end
    local items = get_drawer_items(state)
    local max_scroll = math.max(0, #items - M.max_visible)
    M.drawer_scroll = utils.clamp(M.drawer_scroll - delta, 0, max_scroll)
    return true
end

function M.tick(state, dt)
    local changed = false
    local target = M.drawer_open and 1 or 0
    if math.abs(M.drawer_anim - target) > 0.005 then
        local step = dt * 9
        M.drawer_anim = target > M.drawer_anim and math.min(1, M.drawer_anim + step) or math.max(0, M.drawer_anim - step)
        changed = true
    elseif M.drawer_anim ~= target then
        M.drawer_anim = target
        changed = true
    end

    if M.drawer_open and state.mouse_in_window then
        local new_h = nil
        for _, ir in ipairs(M.item_rects) do
            if utils.point_in_rect(state.mouse_x, state.mouse_y, ir.rect) then
                new_h = ir.idx
                break
            end
        end
        local new_act = nil
        for _, tb in ipairs(M.toolbar_rects) do
            if utils.point_in_rect(state.mouse_x, state.mouse_y, tb.rect) then
                new_act = tb.id
                break
            end
        end
        if new_h ~= M.hovered_idx or new_act ~= M.hovered_action then
            M.hovered_idx = new_h
            M.hovered_action = new_act
            changed = true
        end
    end
    return changed
end

function M.render_drawer(ass, state, bar_top_y)
    if M.drawer_anim <= 0.01 then
        M.drawer_rect = nil
        M.item_rects = {}
        M.row_action_rects = {}
        M.toolbar_rects = {}
        M.tab_rects = {}
        M.close_rect = nil
        return
    end

    local op = utils.ease_out_cubic(M.drawer_anim)
    local scale = state.scale
    local w = utils.round(math.min(560 * scale, state.display_w - 32 * scale))
    local items = get_drawer_items(state)
    local row_h = utils.round(42 * scale)
    local header_h = utils.round(48 * scale)

    -- Compute toolbar layout (supports 1 or 2 rows automatically on narrow windows)
    local tb_list = (M.drawer_tab == "playlist") and get_toolbar_actions(state) or {}
    local tb_fs = math.max(11.5, utils.round(12.5 * scale))
    local tb_h = utils.round(26 * scale)
    local tb_row_h = utils.round(34 * scale)
    local tb_pad_x = utils.round(12 * scale)
    local tb_gap = utils.round(6 * scale)
    local tb_rows = 0
    local tb_placed = {}
    if M.drawer_tab == "playlist" then
        tb_rows = 1
        local cur_x = tb_pad_x
        for _, tb in ipairs(tb_list) do
            local tw = ass_lib.measure_text(tb.label, tb_fs, true) + utils.round(14 * scale)
            if cur_x > tb_pad_x and cur_x + tw > w - tb_pad_x then
                tb_rows = tb_rows + 1
                cur_x = tb_pad_x
            end
            table.insert(tb_placed, {tb = tb, row = tb_rows, rel_x = cur_x, w = tw})
            cur_x = cur_x + tw + tb_gap
        end
    end
    local toolbar_h = tb_rows * tb_row_h + (tb_rows > 0 and utils.round(4 * scale) or 0)

    local visible = math.max(1, math.min(#items, M.max_visible))
    local max_scroll = math.max(0, #items - M.max_visible)
    M.drawer_scroll = utils.clamp(M.drawer_scroll, 0, max_scroll)

    local pad = utils.round(10 * scale)
    local h = header_h + toolbar_h + pad * 2 + visible * row_h
    local slide = (1 - op) * utils.round(14 * scale)
    local x1 = (state.display_w - w) / 2
    local x2 = x1 + w
    local y2 = bar_top_y - utils.round(26 * scale) + slide
    local y1 = math.max(utils.round(18 * scale), y2 - h)
    y2 = y1 + h

    M.drawer_rect = {x1 = x1, y1 = y1, x2 = x2, y2 = y2}
    M.item_rects = {}
    M.row_action_rects = {}
    M.toolbar_rects = {}
    M.tab_rects = {}

    ass_lib.pill(ass, x1, y1, x2, y2, {
        color = "161616",
        opacity = 0.78 * op,
        border = 1.1,
        border_color = "FFFFFF",
        border_opacity = 0.15 * op,
        radius = utils.round(14 * scale),
        shadow_opacity = 0.30 * op,
    })

    local fs = math.max(13.5, utils.round(15 * scale))
    local meta_fs = math.max(12, utils.round(13.5 * scale))
    local accent = state.opts.accent_color or "FF0033"

    -- Tabs header
    local tabs = {
        {id = "playlist", label = string.format("Playlist (%d)", #(state.playlist or {}))},
        {id = "chapters", label = string.format("Chapters (%d)", #(state.chapters or {}))},
    }
    local tx = x1 + utils.round(14 * scale)
    local tcy = y1 + header_h / 2
    for _, tab in ipairs(tabs) do
        local tw = ass_lib.measure_text(tab.label, fs, true) + utils.round(22 * scale)
        local tr = {x1 = tx, y1 = y1 + 4, x2 = tx + tw, y2 = y1 + header_h - 4}
        M.tab_rects[tab.id] = tr
        local active = (M.drawer_tab == tab.id)
        if active then
            ass_lib.rect(ass, tr.x1, tr.y1 + 2, tr.x2, tr.y2 - 2, {
                color = "FFFFFF", opacity = 0.12 * op, radius = utils.round(8 * scale),
            })
            ass_lib.rect(ass, tr.x1 + 8, y1 + header_h - 3, tr.x2 - 8, y1 + header_h - 1, {
                color = accent, opacity = op, radius = 1,
            })
        end
        ass_lib.text(ass, (tr.x1 + tr.x2) / 2, tcy, 5, tab.label, {
            size = fs, bold = active, opacity = (active and 1 or 0.78) * op, shadow = 0.5,
        })
        tx = tr.x2 + utils.round(8 * scale)
    end

    local cr_sz = utils.round(32 * scale)
    M.close_rect = {x1 = x2 - cr_sz - 10, y1 = tcy - cr_sz / 2, x2 = x2 - 10, y2 = tcy + cr_sz / 2}
    ass_lib.icon(ass, (M.close_rect.x1 + M.close_rect.x2) / 2, tcy, utils.round(18 * scale), "close", {opacity = 0.85 * op})

    ass_lib.rect(ass, x1 + 1, y1 + header_h - 1, x2 - 1, y1 + header_h, {
        color = "FFFFFF", opacity = 0.14 * op,
    })

    local cy = y1 + header_h

    -- Playlist management toolbar (auto-wraps cleanly if narrow)
    if M.drawer_tab == "playlist" then
        for _, p in ipairs(tb_placed) do
            local tb = p.tb
            local tb_cy = cy + (p.row - 0.5) * tb_row_h + utils.round(2 * scale)
            local r = {x1 = x1 + p.rel_x, y1 = tb_cy - tb_h / 2, x2 = x1 + p.rel_x + p.w, y2 = tb_cy + tb_h / 2}
            table.insert(M.toolbar_rects, {id = tb.id, rect = r, action = tb.action})
            local is_h = (M.hovered_action == tb.id)
            ass_lib.pill(ass, r.x1, r.y1, r.x2, r.y2, {
                color = tb.active and accent or "FFFFFF",
                opacity = (tb.active and 0.34 or (is_h and 0.18 or 0.08)) * op,
                border_opacity = (tb.active and 0.35 or 0.12) * op,
                radius = tb_h / 2,
            })
            ass_lib.text(ass, (r.x1 + r.x2) / 2, tb_cy, 5, tb.label, {
                size = tb_fs, bold = tb.active, opacity = 0.96 * op, shadow = 0.4,
            })
        end
        ass_lib.rect(ass, x1 + 1, cy + toolbar_h - 1, x2 - 1, cy + toolbar_h, {
            color = "FFFFFF", opacity = 0.10 * op,
        })
        cy = cy + toolbar_h
    end

    cy = cy + pad
    if #items == 0 then
        ass_lib.text(ass, (x1 + x2) / 2, cy + row_h / 2, 5,
            M.drawer_tab == "chapters" and "No chapters in this video" or "Playlist is empty", {
            size = fs, color = "C0C0C0", opacity = 0.90 * op, shadow = 0.5,
        })
        return
    end

    local act_btn_sz = utils.round(22 * scale)
    local act_gap = utils.round(2 * scale)

    for slot = 1, visible do
        local idx = M.drawer_scroll + slot
        local it = items[idx]
        if not it then break end
        local ry1 = cy + (slot - 1) * row_h
        local ry2 = ry1 + row_h
        local rcy = (ry1 + ry2) / 2
        local rr = {x1 = x1 + utils.round(8 * scale), y1 = ry1 + 1, x2 = x2 - utils.round(8 * scale), y2 = ry2 - 1}
        table.insert(M.item_rects, {idx = idx, rect = rr})

        if it.active or M.hovered_idx == idx then
            ass_lib.rect(ass, rr.x1, rr.y1, rr.x2, rr.y2, {
                color = it.active and accent or "FFFFFF",
                opacity = (it.active and 0.22 or 0.12) * op,
                radius = utils.round(8 * scale),
            })
        end

        local left_x = x1 + utils.round(18 * scale)
        if it.active then
            ass_lib.icon(ass, left_x + 4, rcy, utils.round(15 * scale), "play", {
                color = accent, opacity = op,
            })
            left_x = left_x + utils.round(20 * scale)
        end

        local right_edge = x2 - utils.round(14 * scale)
        if M.drawer_tab == "playlist" then
            local rm_r = {x1 = right_edge - act_btn_sz, y1 = rcy - act_btn_sz / 2, x2 = right_edge, y2 = rcy + act_btn_sz / 2}
            local dn_r = {x1 = rm_r.x1 - act_gap - act_btn_sz, y1 = rm_r.y1, x2 = rm_r.x1 - act_gap, y2 = rm_r.y2}
            local up_r = {x1 = dn_r.x1 - act_gap - act_btn_sz, y1 = rm_r.y1, x2 = dn_r.x1 - act_gap, y2 = rm_r.y2}
            table.insert(M.row_action_rects, {idx0 = it.idx0, up = up_r, down = dn_r, rm = rm_r})

            local btn_op = (M.hovered_idx == idx and 0.90 or 0.55) * op
            ass_lib.icon(ass, (up_r.x1 + up_r.x2) / 2, rcy, utils.round(15 * scale), "arrow_up", {
                opacity = (it.idx0 > 0) and btn_op or (0.20 * op),
            })
            ass_lib.icon(ass, (dn_r.x1 + dn_r.x2) / 2, rcy, utils.round(15 * scale), "arrow_down", {
                opacity = (idx < #items) and btn_op or (0.20 * op),
            })
            ass_lib.icon(ass, (rm_r.x1 + rm_r.x2) / 2, rcy, utils.round(14 * scale), "close", {
                opacity = btn_op,
            })
            right_edge = up_r.x1 - utils.round(10 * scale)
        end

        local meta_w = ass_lib.measure_text(it.meta, meta_fs, false) + utils.round(16 * scale)
        local max_t = math.max(80, right_edge - left_x - meta_w)
        local title_txt = utils.utf8_truncate(it.title, max_t, fs, function(s, sz, b)
            return ass_lib.measure_text(s, sz, b)
        end, it.active)

        ass_lib.text(ass, left_x, rcy, 4, title_txt, {
            size = fs, bold = it.active, opacity = (it.active and 1 or 0.95) * op, shadow = 0.5,
        })
        ass_lib.text(ass, right_edge, rcy, 6, it.meta, {
            size = meta_fs, color = "CCCCCC", opacity = 0.85 * op, shadow = 0.5,
        })
    end
end

function M.render_stats(ass, state)
    if not M.stats_open then return end
    local scale = state.scale
    local x1 = utils.round(18 * scale)
    local y1 = utils.round(58 * scale)
    local w = utils.round(math.min(430 * scale, state.display_w - 36 * scale))
    local fs = math.max(12.5, utils.round(14 * scale))
    local line_h = utils.round(23 * scale)

    local vw = mp.get_property_number("video-params/w", 0)
    local vh = mp.get_property_number("video-params/h", 0)
    local fps = mp.get_property_number("estimated-vf-fps", 0)
    local vcodec = mp.get_property("video-codec", "n/a")
    local acodec = mp.get_property("audio-codec-name", "n/a")
    local hwdec = state.hwdec_current or "no"
    local drops = mp.get_property_number("frame-drop-count", 0)
    local vo = mp.get_property("current-vo", "n/a")
    local scale_alg = mp.get_property("scale", "n/a")
    local cache_sec = mp.get_property_number("demuxer-cache-duration", 0)

    local rows = {
        {"Video", utils.utf8_truncate(state.title or "Unknown", w - 130 * scale, fs, function(s, sz, b) return ass_lib.measure_text(s, sz, b) end, false)},
        {"Viewport / Res", string.format("%dx%d  |  %dx%d @ %.2f fps", state.display_w, state.display_h, vw, vh, fps)},
        {"Codecs", string.format("%s  |  Audio: %s", vcodec, acodec)},
        {"HWDEC / VO", string.format("%s  |  vo=%s (%s)", hwdec ~= "" and hwdec or "software", vo, scale_alg)},
        {"Dropped / Cache", string.format("%d dropped  |  %.1fs buffered", drops, cache_sec)},
        {"Playback", string.format("%.2gx speed  |  Vol %d%%", state.speed or 1, utils.round(state.volume or 100))},
    }

    local h = utils.round(44 * scale) + #rows * line_h + utils.round(12 * scale)
    ass_lib.pill(ass, x1, y1, x1 + w, y1 + h, {
        color = "141414", opacity = 0.74, border_opacity = 0.15, radius = utils.round(12 * scale),
    })
    ass_lib.text(ass, x1 + utils.round(16 * scale), y1 + utils.round(21 * scale), 4, "Stats for nerds (I to close)", {
        size = fs + 1.5, bold = true, shadow = 0.6,
    })

    for i, row in ipairs(rows) do
        local ry = y1 + utils.round(44 * scale) + (i - 1) * line_h
        ass_lib.text(ass, x1 + utils.round(16 * scale), ry, 4, row[1], {
            size = fs, color = "BDBDBD", bold = true, shadow = 0.5,
        })
        ass_lib.text(ass, x1 + utils.round(132 * scale), ry, 4, row[2], {
            size = fs, color = "FFFFFF", shadow = 0.5,
        })
    end
end

function M.render_shortcuts(ass, state)
    if not M.shortcuts_open then
        M.shortcuts_rect = nil
        return
    end
    local scale = state.scale
    local w = utils.round(math.min(600 * scale, state.display_w - 36 * scale))
    local pairs_list = {
        {"Space / K", "Play / Pause"},
        {"J / L", "Seek -10s / +10s"},
        {"Left / Right", "Seek -5s / +5s"},
        {"0 - 9", "Seek 0% to 90%"},
        {"F / DblClick", "Fullscreen"},
        {"M / Up / Down", "Mute / Volume"},
        {"C / V", "Toggle / Cycle Subtitles"},
        {"A", "Cycle Audio Track"},
        {"Ctrl+O / Shift+O", "Open File / Folder"},
        {"Alt+A / Alt+S", "Load Ext Audio / Sub"},
        {"< / > / BS", "Speed - / + / Reset"},
        {"G / RightClick", "Settings Menu"},
        {"P / H", "Playlist / Chapters"},
        {"Shift + N / P", "Next / Prev Video"},
        {"Shift + I", "Picture-in-Picture"},
        {"S / I / ?", "Screenshot / Stats / Help"},
    }
    local cols = 2
    local rows_n = math.ceil(#pairs_list / cols)
    local row_h = utils.round(31 * scale)
    local header_h = utils.round(48 * scale)
    local h = header_h + rows_n * row_h + utils.round(20 * scale)
    local x1 = (state.display_w - w) / 2
    local y1 = (state.display_h - h) / 2
    M.shortcuts_rect = {x1 = x1, y1 = y1, x2 = x1 + w, y2 = y1 + h}

    ass_lib.pill(ass, x1, y1, x1 + w, y1 + h, {
        color = "161616", opacity = 0.82, border = 1.1, border_opacity = 0.16, radius = utils.round(14 * scale),
        shadow_opacity = 0.35,
    })
    ass_lib.text(ass, x1 + utils.round(20 * scale), y1 + header_h / 2, 4, "Keyboard Shortcuts", {
        size = utils.round(17 * scale), bold = true, shadow = 0.6,
    })
    ass_lib.text(ass, x1 + w - utils.round(20 * scale), y1 + header_h / 2, 6, "Click or Esc to close", {
        size = utils.round(13 * scale), color = "CCCCCC", shadow = 0.5,
    })
    ass_lib.rect(ass, x1 + 1, y1 + header_h, x1 + w - 1, y1 + header_h + 1, {color = "FFFFFF", opacity = 0.14})

    local fs = math.max(12.5, utils.round(14 * scale))
    local col_w = w / 2
    for idx, entry in ipairs(pairs_list) do
        local col = (idx - 1) % 2
        local row = math.floor((idx - 1) / 2)
        local cx = x1 + utils.round(20 * scale) + col * col_w
        local cy = y1 + header_h + utils.round(18 * scale) + row * row_h
        ass_lib.text(ass, cx, cy, 4, entry[1], {size = fs, bold = true, color = "FF6677", shadow = 0.5})
        ass_lib.text(ass, cx + utils.round(124 * scale), cy, 4, entry[2], {size = fs, color = "F0F0F0", shadow = 0.5})
    end
end

return M
