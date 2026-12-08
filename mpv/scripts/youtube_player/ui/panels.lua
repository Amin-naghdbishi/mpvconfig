-- ui/panels.lua
-- Secondary panels with YouTube-like transparency & balanced typography:
-- 1. Tabbed Playlist & Chapters Drawer (P / H / ^ button)
-- 2. Stats for Nerds floating telemetry card (I)
-- 3. Keyboard Shortcuts Hints modal (?)

local utils = require "lib/utils"
local ass_lib = require "lib/ass"

local M = {
    drawer_open = false,
    drawer_tab = "playlist", -- "playlist" | "chapters"
    drawer_anim = 0,
    drawer_scroll = 0,
    drawer_rect = nil,
    shortcuts_rect = nil,
    tab_rects = {},
    item_rects = {},
    close_rect = nil,
    hovered_idx = nil,
    max_visible = 8,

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
            table.insert(out, {
                index = i,
                title = name,
                meta = item.current and "Playing" or tostring(i),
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
        if new_h ~= M.hovered_idx then
            M.hovered_idx = new_h
            changed = true
        end
    end
    return changed
end

function M.render_drawer(ass, state, bar_top_y)
    if M.drawer_anim <= 0.01 then
        M.drawer_rect = nil
        M.item_rects = {}
        M.tab_rects = {}
        M.close_rect = nil
        return
    end

    local op = utils.ease_out_cubic(M.drawer_anim)
    local scale = state.scale
    local w = utils.round(math.min(480 * scale, state.display_w - 32 * scale))
    local items = get_drawer_items(state)
    local row_h = utils.round(42 * scale)
    local header_h = utils.round(48 * scale)
    local visible = math.max(1, math.min(#items, M.max_visible))
    local max_scroll = math.max(0, #items - M.max_visible)
    M.drawer_scroll = utils.clamp(M.drawer_scroll, 0, max_scroll)

    local pad = utils.round(10 * scale)
    local h = header_h + pad * 2 + visible * row_h
    local slide = (1 - op) * utils.round(14 * scale)
    local x1 = (state.display_w - w) / 2
    local x2 = x1 + w
    local y2 = bar_top_y - utils.round(26 * scale) + slide
    local y1 = math.max(utils.round(18 * scale), y2 - h)
    y2 = y1 + h

    M.drawer_rect = {x1 = x1, y1 = y1, x2 = x2, y2 = y2}
    M.item_rects = {}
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

    local cy = y1 + header_h + pad
    if #items == 0 then
        ass_lib.text(ass, (x1 + x2) / 2, cy + row_h / 2, 5,
            M.drawer_tab == "chapters" and "No chapters in this video" or "Playlist is empty", {
            size = fs, color = "C0C0C0", opacity = 0.90 * op, shadow = 0.5,
        })
        return
    end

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

        local meta_w = ass_lib.measure_text(it.meta, meta_fs, false) + utils.round(18 * scale)
        local max_t = math.max(80, (x2 - utils.round(16 * scale)) - left_x - meta_w)
        local title_txt = utils.utf8_truncate(it.title, max_t, fs, function(s, sz, b)
            return ass_lib.measure_text(s, sz, b)
        end, it.active)

        ass_lib.text(ass, left_x, rcy, 4, title_txt, {
            size = fs, bold = it.active, opacity = (it.active and 1 or 0.95) * op, shadow = 0.5,
        })
        ass_lib.text(ass, x2 - utils.round(16 * scale), rcy, 6, it.meta, {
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
    local w = utils.round(math.min(580 * scale, state.display_w - 36 * scale))
    local pairs_list = {
        {"Space / K", "Play / Pause"},
        {"J / L", "Seek -10s / +10s"},
        {"Left / Right", "Seek -5s / +5s"},
        {"0 - 9", "Seek 0% to 90%"},
        {"F / DblClick", "Fullscreen"},
        {"M / Up / Down", "Mute / Volume"},
        {"C / V", "Toggle / Cycle Subtitles"},
        {"A", "Cycle Audio Track"},
        {"< / > / BS", "Speed - / + / Reset"},
        {"G", "Settings Menu"},
        {"P / H", "Playlist / Chapters"},
        {"Shift + N / P", "Next / Prev Media"},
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
        ass_lib.text(ass, cx + utils.round(108 * scale), cy, 4, entry[2], {size = fs, color = "F0F0F0", shadow = 0.5})
    end
end

return M
