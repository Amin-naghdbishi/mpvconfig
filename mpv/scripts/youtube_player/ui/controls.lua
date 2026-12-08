-- ui/controls.lua
-- Modern 2025/2026 YouTube frosted-pill control bar, top title scrim,
-- expanding volume slider pill, center drawer toggle, and right action pill.

local utils = require "lib/utils"
local ass_lib = require "lib/ass"
local playlist_mgr = require "lib/playlist_mgr"
local screenshot = require "lib/screenshot"

local M = {
    buttons = {},         -- interactive clickable regions rebuilt per layout
    vol_slider_rect = nil,
    vol_pill_rect = nil,
    vol_expand = 0,       -- 0..1 animated volume slider expansion
    vol_dragging = false,
    pressed_btn_id = nil, -- active button pressed down
    gear_angle = 0,       -- 0..30 deg smooth rotation when settings open
    hovered_id = nil,
    bar_top_y = 0,
}

local function add_btn(id, rect, tooltip, on_click, opts)
    opts = opts or {}
    table.insert(M.buttons, {
        id = id,
        rect = rect,
        tooltip = tooltip,
        on_click = on_click,
        on_right_click = opts.on_right_click,
        on_wheel = opts.on_wheel,
        is_pill_item = opts.is_pill_item,
    })
end

function M.update_layout(state)
    M.buttons = {}
    local scale = state.scale
    local w, h = state.display_w, state.display_h
    local margin_x = utils.round(18 * scale)
    local pill_h = utils.round(42 * scale)
    local cy = h - utils.round(31 * scale)
    local y1 = cy - pill_h / 2
    local y2 = cy + pill_h / 2
    local gap = utils.round(8 * scale)

    M.bar_top_y = y1

    -- === Left Cluster ===
    local x = margin_x

    -- 1. Play / Pause circle
    local pp_r = {x1 = x, y1 = y1, x2 = x + pill_h, y2 = y2, cx = x + pill_h / 2, cy = cy}
    add_btn("play_pause", pp_r, state.paused and "Play (Space)" or "Pause (Space)", function()
        mp.commandv("cycle", "pause")
        if state.trigger_playpause_feedback then
            state.trigger_playpause_feedback()
        end
    end)
    x = pp_r.x2 + gap

    -- 2. Previous / Next paired pill
    local has_pl = (state.playlist_count or 0) > 1
    if has_pl or w >= 700 * scale then
        local nav_w = utils.round(74 * scale)
        local half = nav_w / 2
        local prev_r = {x1 = x, y1 = y1, x2 = x + half, y2 = y2, cx = x + half / 2, cy = cy}
        local next_r = {x1 = x + half, y1 = y1, x2 = x + nav_w, y2 = y2, cx = x + half + half / 2, cy = cy}
        M.nav_pill_rect = {x1 = x, y1 = y1, x2 = x + nav_w, y2 = y2}
        add_btn("pl_prev", prev_r, "Previous / Restart (Shift+P)", function()
            playlist_mgr.prev_video(state)
        end, {is_pill_item = true})
        add_btn("pl_next", next_r, "Next Video (Shift+N)", function()
            playlist_mgr.next_video(state)
        end, {is_pill_item = true})
        x = x + nav_w + gap
    else
        M.nav_pill_rect = nil
    end

    -- 3. Expanding Volume Pill
    local slider_extra = utils.round(98 * scale) * M.vol_expand
    local vol_w = pill_h + slider_extra
    M.vol_pill_rect = {x1 = x, y1 = y1, x2 = x + vol_w, y2 = y2}
    local mute_r = {x1 = x, y1 = y1, x2 = x + pill_h, y2 = y2, cx = x + pill_h / 2, cy = cy}
    add_btn("mute", mute_r, state.muted and "Unmute (M)" or "Mute (M)", function()
        mp.commandv("cycle", "mute")
    end, {
        is_pill_item = true,
        on_wheel = function(delta)
            mp.commandv("add", "volume", delta * (state.opts.wheel_volume_step or 5))
            if state.trigger_volume_feedback then state.trigger_volume_feedback() end
        end
    })

    if M.vol_expand > 0.25 then
        local sx1 = x + pill_h + utils.round(2 * scale)
        local sx2 = x + vol_w - utils.round(14 * scale)
        M.vol_slider_rect = {x1 = sx1, y1 = y1, x2 = sx2, y2 = y2, cy = cy, w = math.max(10, sx2 - sx1)}
    else
        M.vol_slider_rect = nil
    end
    x = x + vol_w + gap

    -- 4. Time Pill (Current / Total or Remaining)
    local cur_str = utils.format_time(state.time_pos or 0, state.duration)
    local right_str
    if state.show_remaining and state.duration and state.duration > 0 then
        right_str = "-" .. utils.format_time(math.max(0, state.duration - (state.time_pos or 0)), state.duration)
    else
        right_str = utils.format_time(state.duration or 0, state.duration)
    end
    local time_label = cur_str .. " / " .. right_str
    local time_fs = math.max(13, utils.round(15 * scale))
    local time_tw = ass_lib.measure_text(time_label, time_fs, true)
    local time_w = time_tw + utils.round(28 * scale)
    local time_r = {x1 = x, y1 = y1, x2 = x + time_w, y2 = y2, cx = x + time_w / 2, cy = cy, label = time_label, fs = time_fs}
    add_btn("time", time_r, "Toggle remaining time", function()
        state.show_remaining = not state.show_remaining
    end)
    x = x + time_w + gap
    M.time_pill_rect = time_r

    -- === Center Up-Chevron Pill ===
    local center_cx = w / 2
    local center_r = {
        x1 = center_cx - pill_h / 2,
        y1 = y1,
        x2 = center_cx + pill_h / 2,
        y2 = y2,
        cx = center_cx,
        cy = cy,
    }
    M.center_pill_rect = center_r
    add_btn("center_drawer", center_r, "Playlist & Chapters (P)", function()
        state.toggle_panel("playlist")
    end)

    -- === Right Action Pill ===
    local right_items = {
        {id = "screenshot", icon = "screenshot", tip = "Screenshot (S)", action = function()
            screenshot.capture(state, "subtitles")
        end},
        {id = "pip", icon = "pip", tip = "Picture-in-Picture (Shift+I)", action = function()
            state.toggle_pip()
        end},
        {id = "playlist", icon = "playlist", tip = "Playlist & Chapters (P)", action = function()
            state.toggle_panel("playlist")
        end},
        {id = "subtitles", icon = "subtitles", tip = "Subtitles (C) / Right-click cycle", action = function()
            mp.commandv("cycle", "sub-visibility")
            if state.trigger_sub_feedback then state.trigger_sub_feedback() end
        end, right_action = function()
            mp.commandv("cycle", "sub")
            if state.trigger_sub_feedback then state.trigger_sub_feedback() end
        end},
        {id = "settings", icon = "settings", tip = "Settings (G)", action = function()
            state.toggle_menu()
        end},
        {id = "fullscreen", icon = state.fullscreen and "fs_exit" or "fs_enter", tip = "Fullscreen (F)", action = function()
            mp.commandv("cycle", "fullscreen")
        end},
    }

    if w < 640 * scale then
        right_items = {right_items[4], right_items[5], right_items[6]}
    elseif w < 840 * scale then
        right_items = {right_items[2], right_items[3], right_items[4], right_items[5], right_items[6]}
    end

    local item_w = utils.round(40 * scale)
    local pad_side = utils.round(6 * scale)
    local right_w = #right_items * item_w + pad_side * 2
    local rx1 = w - margin_x - right_w
    M.right_pill_rect = {x1 = rx1, y1 = y1, x2 = w - margin_x, y2 = y2}

    for i, item in ipairs(right_items) do
        local bx1 = rx1 + pad_side + (i - 1) * item_w
        local bx2 = bx1 + item_w
        local br = {x1 = bx1, y1 = y1, x2 = bx2, y2 = y2, cx = (bx1 + bx2) / 2, cy = cy, icon = item.icon}
        add_btn(item.id, br, item.tip, item.action, {
            is_pill_item = true,
            on_right_click = item.right_action,
        })
    end

    -- 5. Current Chapter Pill (placed between Time pill and Center pill if space permits)
    M.chapter_pill_rect = nil
    if state.chapters and #state.chapters > 0 then
        local ch = utils.get_chapter_at(state.chapters, state.time_pos or 0)
        local max_ch_w = (center_r.x1 - gap) - x
        if ch and ch.title and ch.title ~= "" and max_ch_w > 105 * scale then
            local ch_fs = math.max(12.5, utils.round(14 * scale))
            local pad = utils.round(26 * scale)
            local ch_label = utils.utf8_truncate(ch.title, max_ch_w - pad, ch_fs, function(s, sz, b)
                return ass_lib.measure_text(s, sz, b)
            end, false)
            if ch_label ~= "" then
                local tw = ass_lib.measure_text(ch_label, ch_fs, false)
                local cw = math.min(max_ch_w, tw + pad)
                local cr = {x1 = x, y1 = y1, x2 = x + cw, y2 = y2, cx = x + cw / 2, cy = cy, label = ch_label, fs = ch_fs}
                M.chapter_pill_rect = cr
                add_btn("chapter_pill", cr, "View Chapters (H)", function()
                    state.toggle_panel("chapters")
                end)
            end
        end
    end
end

function M.set_volume_from_x(state, mx)
    if not M.vol_slider_rect then return end
    local frac = utils.clamp((mx - M.vol_slider_rect.x1) / M.vol_slider_rect.w, 0, 1)
    local vol = utils.round(frac * 100)
    mp.set_property_number("volume", vol)
    if vol > 0 and state.muted then
        mp.set_property_bool("mute", false)
    end
end

function M.on_mouse_down(state)
    if M.vol_slider_rect and utils.point_in_rect(state.mouse_x, state.mouse_y, M.vol_slider_rect) then
        M.vol_dragging = true
        M.pressed_btn_id = nil
        M.set_volume_from_x(state, state.mouse_x)
        return true
    end
    for _, btn in ipairs(M.buttons) do
        if utils.point_in_rect(state.mouse_x, state.mouse_y, btn.rect) then
            M.pressed_btn_id = btn.id
            return true
        end
    end
    return false
end

function M.on_right_click(state)
    for _, btn in ipairs(M.buttons) do
        if btn.on_right_click and utils.point_in_rect(state.mouse_x, state.mouse_y, btn.rect) then
            btn.on_right_click()
            return true
        end
    end
    return false
end

function M.on_mouse_move(state)
    if M.vol_dragging then
        M.set_volume_from_x(state, state.mouse_x)
    end
end

function M.on_mouse_up(state)
    if M.vol_dragging then
        M.vol_dragging = false
        M.pressed_btn_id = nil
        return
    end
    if M.pressed_btn_id and state then
        local target_id = M.pressed_btn_id
        M.pressed_btn_id = nil
        for _, btn in ipairs(M.buttons) do
            if btn.id == target_id and utils.point_in_rect(state.mouse_x, state.mouse_y, btn.rect) then
                btn.on_click()
                return
            end
        end
    end
    M.pressed_btn_id = nil
end

function M.on_wheel(state, delta)
    if M.vol_pill_rect and utils.point_in_rect(state.mouse_x, state.mouse_y, M.vol_pill_rect) then
        mp.commandv("add", "volume", delta * (state.opts.wheel_volume_step or 5))
        if state.trigger_volume_feedback then state.trigger_volume_feedback() end
        return true
    end
    return false
end

function M.hit_any(mx, my)
    if M.vol_pill_rect and utils.point_in_rect(mx, my, M.vol_pill_rect) then return true end
    if M.right_pill_rect and utils.point_in_rect(mx, my, M.right_pill_rect) then return true end
    if M.nav_pill_rect and utils.point_in_rect(mx, my, M.nav_pill_rect) then return true end
    for _, btn in ipairs(M.buttons) do
        if utils.point_in_rect(mx, my, btn.rect) then return true end
    end
    return false
end

function M.tick(state, dt)
    local changed = false
    local vol_hovered = M.vol_dragging or (state.mouse_in_window and M.vol_pill_rect and utils.point_in_rect(state.mouse_x, state.mouse_y, M.vol_pill_rect))
    local v_target = vol_hovered and 1 or 0
    if math.abs(M.vol_expand - v_target) > 0.005 then
        local step = dt * 10
        M.vol_expand = v_target > M.vol_expand and math.min(1, M.vol_expand + step) or math.max(0, M.vol_expand - step)
        changed = true
    elseif M.vol_expand ~= v_target then
        M.vol_expand = v_target
        changed = true
    end

    local g_target = state.menu_open and 32 or 0
    if math.abs(M.gear_angle - g_target) > 0.2 then
        local g_step = dt * 240
        M.gear_angle = g_target > M.gear_angle and math.min(g_target, M.gear_angle + g_step) or math.max(0, M.gear_angle - g_step)
        changed = true
    elseif M.gear_angle ~= g_target then
        M.gear_angle = g_target
        changed = true
    end

    local new_hover = nil
    if state.mouse_in_window and not state.menu_open and not state.panel_open then
        for _, btn in ipairs(M.buttons) do
            if utils.point_in_rect(state.mouse_x, state.mouse_y, btn.rect) then
                new_hover = btn.id
                break
            end
        end
    end
    if new_hover ~= M.hovered_id then
        M.hovered_id = new_hover
        changed = true
    end
    return changed
end

function M.render(ass, state, opacity)
    if opacity <= 0.01 then return end
    local scale = state.scale
    local w, h = state.display_w, state.display_h
    local accent = state.opts.accent_color or "FF0033"

    -- Top & Bottom subtle gradients
    if state.opts.show_title then
        ass_lib.gradient_scrim(ass, 0, 0, w, utils.round(108 * scale), "top", 0.50 * opacity, 8)
    end
    ass_lib.gradient_scrim(ass, 0, h - utils.round(154 * scale), w, h, "bottom", 0.68 * opacity, 10)

    -- Top-left Video Title (matching Screenshots 1-3)
    if state.opts.show_title and state.title and state.title ~= "" then
        local title_fs = math.max(16, utils.round(21 * scale))
        local pad_x = utils.round(24 * scale)
        local pad_y = utils.round(20 * scale)
        local max_tw = math.max(120, w - pad_x * 2 - utils.round(140 * scale))
        local title_txt = utils.utf8_truncate(state.title, max_tw, title_fs, function(s, sz, b)
            return ass_lib.measure_text(s, sz, b)
        end, true)
        ass_lib.text(ass, pad_x, pad_y, 7, title_txt, {
            size = title_fs,
            bold = true,
            opacity = opacity,
            shadow = 1.6,
            shadow_opacity = 0.65 * opacity,
        })
    end

    -- Top-right speed badge when non-default
    local badge_x = w - utils.round(24 * scale)
    local badge_y = utils.round(20 * scale)
    if math.abs((state.speed or 1) - 1) > 0.01 then
        local spd_txt = string.format("%.2gx", state.speed):gsub("%.00x", "x"):gsub("(%.[1-9])0x", "%1x")
        local bfs = math.max(12, utils.round(13.5 * scale))
        local bw = ass_lib.measure_text(spd_txt, bfs, true) + utils.round(20 * scale)
        local bh = bfs + utils.round(10 * scale)
        ass_lib.pill(ass, badge_x - bw, badge_y, badge_x, badge_y + bh, {
            color = "141414",
            opacity = 0.58 * opacity,
            border_opacity = 0.16 * opacity,
            radius = bh / 2,
        })
        ass_lib.text(ass, badge_x - bw / 2, badge_y + bh / 2, 5, spd_txt, {
            size = bfs,
            bold = true,
            opacity = opacity,
            shadow = 0.6,
        })
    end

    local icon_sz = utils.round(21 * scale)

    local function draw_hover_circle(btn)
        if M.hovered_id == btn.id then
            local r = utils.round(17 * scale)
            ass_lib.rect(ass, btn.rect.cx - r, btn.rect.cy - r, btn.rect.cx + r, btn.rect.cy + r, {
                color = "FFFFFF",
                opacity = 0.14 * opacity,
                radius = r,
            })
        end
    end

    -- 1. Play / Pause pill
    for _, btn in ipairs(M.buttons) do
        if btn.id == "play_pause" then
            ass_lib.pill(ass, btn.rect.x1, btn.rect.y1, btn.rect.x2, btn.rect.y2, {
                opacity = (M.hovered_id == "play_pause" and 0.68 or 0.50) * opacity,
                border_opacity = 0.14 * opacity,
            })
            local p_icon = state.eof_reached and "replay" or (state.paused and "play" or "pause")
            ass_lib.icon(ass, btn.rect.cx, btn.rect.cy, icon_sz, p_icon, {opacity = opacity})
            break
        end
    end

    -- 2. Prev / Next paired pill
    if M.nav_pill_rect then
        local np = M.nav_pill_rect
        ass_lib.pill(ass, np.x1, np.y1, np.x2, np.y2, {
            opacity = 0.50 * opacity,
            border_opacity = 0.14 * opacity,
        })
        for _, btn in ipairs(M.buttons) do
            if btn.id == "pl_prev" or btn.id == "pl_next" then
                draw_hover_circle(btn)
                local dim = ((state.playlist_count or 0) <= 1) and 0.45 or 1.0
                ass_lib.icon(ass, btn.rect.cx, btn.rect.cy, utils.round(19 * scale), btn.id, {
                    opacity = dim * opacity,
                })
            end
        end
    end

    -- 3. Volume pill + expanding slider
    if M.vol_pill_rect then
        local vp = M.vol_pill_rect
        ass_lib.pill(ass, vp.x1, vp.y1, vp.x2, vp.y2, {
            opacity = 0.50 * opacity,
            border_opacity = 0.14 * opacity,
        })
        for _, btn in ipairs(M.buttons) do
            if btn.id == "mute" then
                draw_hover_circle(btn)
                local vol = state.volume or 100
                local v_icon = "volume_high"
                if state.muted or vol <= 0 then
                    v_icon = "volume_mute"
                elseif vol < 35 then
                    v_icon = "volume_low"
                elseif vol < 70 then
                    v_icon = "volume_medium"
                end
                ass_lib.icon(ass, btn.rect.cx, btn.rect.cy, icon_sz, v_icon, {opacity = opacity})
                break
            end
        end
        if M.vol_slider_rect and M.vol_expand > 0.25 then
            local sr = M.vol_slider_rect
            local s_op = utils.clamp((M.vol_expand - 0.25) / 0.75, 0, 1) * opacity
            local th = utils.round(4 * scale)
            local vol_frac = state.muted and 0 or utils.clamp((state.volume or 100) / 100, 0, 1)
            local fill_x = sr.x1 + sr.w * vol_frac
            ass_lib.rect(ass, sr.x1, sr.cy - th / 2, sr.x2, sr.cy + th / 2, {
                color = "FFFFFF",
                opacity = 0.28 * s_op,
                radius = th / 2,
            })
            if fill_x > sr.x1 + 1 then
                ass_lib.rect(ass, sr.x1, sr.cy - th / 2, fill_x, sr.cy + th / 2, {
                    color = "FFFFFF",
                    opacity = 0.96 * s_op,
                    radius = th / 2,
                })
            end
            local kr = utils.round(6.5 * scale)
            ass_lib.rect(ass, fill_x - kr, sr.cy - kr, fill_x + kr, sr.cy + kr, {
                color = "FFFFFF",
                opacity = s_op,
                radius = kr,
            })
        end
    end

    -- 4. Time pill
    if M.time_pill_rect then
        local tr = M.time_pill_rect
        ass_lib.pill(ass, tr.x1, tr.y1, tr.x2, tr.y2, {
            opacity = (M.hovered_id == "time" and 0.68 or 0.50) * opacity,
            border_opacity = 0.14 * opacity,
        })
        ass_lib.text(ass, tr.cx, tr.cy, 5, tr.label, {
            size = tr.fs,
            bold = true,
            opacity = opacity,
            shadow = 0.6,
        })
    end

    -- 5. Current Chapter Pill
    if M.chapter_pill_rect then
        local cr = M.chapter_pill_rect
        ass_lib.pill(ass, cr.x1, cr.y1, cr.x2, cr.y2, {
            opacity = (M.hovered_id == "chapter_pill" and 0.68 or 0.50) * opacity,
            border_opacity = 0.14 * opacity,
        })
        ass_lib.text(ass, cr.cx, cr.cy, 5, cr.label, {
            size = cr.fs,
            bold = false,
            opacity = 0.94 * opacity,
            shadow = 0.6,
        })
    end

    -- 6. Center Drawer Pill (up chevron)
    if M.center_pill_rect then
        local cp = M.center_pill_rect
        ass_lib.pill(ass, cp.x1, cp.y1, cp.x2, cp.y2, {
            opacity = (M.hovered_id == "center_drawer" and 0.68 or 0.50) * opacity,
            border_opacity = 0.14 * opacity,
        })
        ass_lib.icon(ass, cp.cx, cp.cy, icon_sz, state.panel_open and "chevron_down" or "chevron_up", {
            opacity = opacity,
        })
    end

    -- 7. Right Action Pill
    if M.right_pill_rect then
        local rp = M.right_pill_rect
        ass_lib.pill(ass, rp.x1, rp.y1, rp.x2, rp.y2, {
            opacity = 0.50 * opacity,
            border_opacity = 0.14 * opacity,
        })
        for _, btn in ipairs(M.buttons) do
            if btn.is_pill_item and btn.rect.icon then
                draw_hover_circle(btn)
                local rot = (btn.id == "settings") and M.gear_angle or 0
                local icon_op = opacity
                if btn.id == "subtitles" and (state.sub_count or 0) == 0 then
                    icon_op = 0.45 * opacity
                end
                ass_lib.icon(ass, btn.rect.cx, btn.rect.cy, icon_sz, btn.rect.icon, {
                    opacity = icon_op,
                    rotate = rot,
                })

                if btn.id == "subtitles" and state.sub_visible and (state.sub_count or 0) > 0 then
                    local uw = utils.round(17 * scale)
                    local uy = btn.rect.cy + utils.round(12 * scale)
                    ass_lib.rect(ass, btn.rect.cx - uw / 2, uy, btn.rect.cx + uw / 2, uy + utils.round(2.5 * scale), {
                        color = accent,
                        opacity = opacity,
                        radius = 1,
                    })
                end

                if btn.id == "pip" and state.pip_active then
                    local dr = utils.round(2.4 * scale)
                    local dy = btn.rect.cy + utils.round(12.5 * scale)
                    ass_lib.rect(ass, btn.rect.cx - dr, dy - dr, btn.rect.cx + dr, dy + dr, {
                        color = accent,
                        opacity = opacity,
                        radius = dr,
                    })
                end

                if btn.id == "settings" and state.is_hd then
                    local bx1 = btn.rect.cx + utils.round(2 * scale)
                    local by1 = btn.rect.cy - utils.round(12 * scale)
                    local bw = utils.round(17 * scale)
                    local bh = utils.round(10 * scale)
                    ass_lib.rect(ass, bx1, by1, bx1 + bw, by1 + bh, {
                        color = accent,
                        opacity = opacity,
                        radius = 2.5 * scale,
                    })
                    ass_lib.text(ass, bx1 + bw / 2, by1 + bh / 2, 5, state.is_4k and "4K" or "HD", {
                        size = math.max(8, utils.round(8.5 * scale)),
                        bold = true,
                        opacity = opacity,
                    })
                end
            end
        end
    end

    -- Hover Tooltip
    if M.hovered_id and not state.menu_open and not state.panel_open and not state.timeline_hovered then
        for _, btn in ipairs(M.buttons) do
            if btn.id == M.hovered_id and btn.tooltip then
                ass_lib.tooltip(ass, btn.rect.cx, btn.rect.y1 - utils.round(24 * scale), btn.tooltip, scale, opacity, w)
                break
            end
        end
    end
end

return M
