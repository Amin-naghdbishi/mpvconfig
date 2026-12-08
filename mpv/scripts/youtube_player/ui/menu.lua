-- ui/menu.lua
-- Modern YouTube-style Settings popover menu with translucent glass panel,
-- submenus, toggle switches, custom speed stepper, subtitle styling, and video options.

local utils = require "lib/utils"
local ass_lib = require "lib/ass"

local M = {
    open = false,
    anim = 0,             -- 0..1 fade & slide
    stack = {},           -- navigation stack of menu views
    scroll_idx = 0,
    hovered_idx = nil,
    selected_idx = nil,
    rect = nil,
    row_rects = {},
    header_rect = nil,
    max_visible = 8,
}

local function format_speed_label(spd)
    if math.abs(spd - 1) < 0.01 then return "Normal" end
    return string.format("%.2gx", spd):gsub("%.00x", "x"):gsub("(%.[1-9])0x", "%1x")
end

local function has_dynaudnorm()
    local af = mp.get_property_native("af") or {}
    for _, f in ipairs(af) do
        if f.name == "lavfi" and f.params and f.params.graph and f.params.graph:find("dynaudnorm", 1, true) then
            return true
        end
        if f.label == "yt_norm" then
            return true
        end
    end
    return false
end

local function toggle_dynaudnorm()
    if has_dynaudnorm() then
        mp.commandv("af", "remove", "@yt_norm")
        mp.commandv("af", "remove", "lavfi=[dynaudnorm=f=150:g=15]")
    else
        mp.commandv("af", "add", "@yt_norm:lavfi=[dynaudnorm=f=150:g=15]")
    end
end

local function build_view(view_id, state)
    local tracks = state.tracks or {}

    if view_id == "main" then
        local sub_val = "Off"
        if state.sub_visible and state.active_sub_label then
            sub_val = state.active_sub_label
        elseif state.sub_visible and (state.sub_count or 0) > 0 then
            sub_val = "On"
        end
        local norm_on = has_dynaudnorm()
        local loop_on = mp.get_property("loop-file") == "inf"

        return {
            title = nil,
            items = {
                {
                    icon = "norm",
                    label = "Stable Volume",
                    kind = "toggle",
                    checked = norm_on,
                    action = function() toggle_dynaudnorm() end,
                },
                {
                    icon = "loop",
                    label = "Loop Video",
                    kind = "toggle",
                    checked = loop_on,
                    action = function() mp.commandv("cycle-values", "loop-file", "inf", "no") end,
                },
                {
                    icon = "audio",
                    label = "Audio track",
                    kind = "submenu",
                    value = state.active_audio_label or "Default",
                    target = "audio",
                },
                {
                    icon = "subtitles",
                    label = "Subtitles/CC",
                    kind = "submenu",
                    value = sub_val,
                    target = "sub",
                },
                {
                    icon = "speed",
                    label = "Playback speed",
                    kind = "submenu",
                    value = format_speed_label(state.speed or 1),
                    target = "speed",
                },
                {
                    icon = "tune",
                    label = "Video & Quality",
                    kind = "submenu",
                    value = (state.hwdec_current and state.hwdec_current ~= "no" and state.hwdec_current ~= "")
                        and ("HW (" .. state.hwdec_current .. ")") or "SW",
                    target = "video",
                },
                {
                    icon = "info",
                    label = "Stats for nerds",
                    kind = "action",
                    value = "",
                    close_on_run = true,
                    action = function() state.toggle_stats() end,
                },
                {
                    icon = "keyboard",
                    label = "Keyboard shortcuts",
                    kind = "action",
                    value = "?",
                    close_on_run = true,
                    action = function() state.toggle_shortcuts() end,
                },
            }
        }
    elseif view_id == "speed" then
        local speeds = {0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0}
        local cur = state.speed or 1.0
        local items = {}
        for _, sp in ipairs(speeds) do
            table.insert(items, {
                label = (sp == 1.0) and "Normal (1x)" or string.format("%.2gx", sp):gsub("%.00x", "x"):gsub("(%.[1-9])0x", "%1x"),
                kind = "radio",
                checked = math.abs(cur - sp) < 0.02,
                action = function()
                    mp.set_property_number("speed", sp)
                end,
            })
        end
        table.insert(items, {
            label = "Custom (" .. format_speed_label(cur) .. ")",
            kind = "stepper",
            on_minus = function() mp.set_property_number("speed", utils.clamp(cur - 0.05, 0.1, 4.0)) end,
            on_plus = function() mp.set_property_number("speed", utils.clamp(cur + 0.05, 0.1, 4.0)) end,
        })
        return {title = "Playback speed", items = items}

    elseif view_id == "sub" then
        local items = {
            {
                label = "Subtitles enabled",
                kind = "toggle",
                checked = state.sub_visible,
                action = function() mp.commandv("cycle", "sub-visibility") end,
            },
            {
                label = "Subtitle style & delay",
                kind = "submenu",
                value = "",
                target = "sub_style",
            },
            {
                label = "Off",
                kind = "radio",
                checked = (not state.sub_visible) or (state.sid == "no" or state.sid == false),
                action = function()
                    mp.set_property_bool("sub-visibility", false)
                end,
            },
        }
        for _, tr in ipairs(tracks) do
            if tr.type == "sub" then
                table.insert(items, {
                    label = utils.format_track_label(tr, "sub"),
                    kind = "radio",
                    checked = state.sub_visible and tr.selected,
                    action = function()
                        mp.set_property_number("sid", tr.id)
                        mp.set_property_bool("sub-visibility", true)
                    end,
                })
            end
        end
        return {title = "Subtitles/CC", items = items}

    elseif view_id == "sub_style" then
        local fs = mp.get_property_number("sub-font-size", 44)
        local delay = mp.get_property_number("sub-delay", 0)
        local margin_y = mp.get_property_number("sub-margin-y", 58)
        local sub_color = (mp.get_property("sub-color") or "#FFFFFFFF"):upper()
        local sub_font = mp.get_property("sub-font") or "Roboto"

        local function cycle_val(prop, list)
            local cur = mp.get_property(prop)
            local idx = 1
            for i, v in ipairs(list) do
                if tostring(v.val):lower() == tostring(cur):lower() then
                    idx = (i % #list) + 1
                    break
                end
            end
            mp.set_property(prop, list[idx].val)
        end

        local fonts = {
            {name = "Roboto", val = "Roboto"},
            {name = "Noto Sans", val = "Noto Sans"},
            {name = "Sans Serif", val = "sans-serif"},
            {name = "Monospace", val = "monospace"},
        }
        local colors = {
            {name = "White", val = "#FFFFFFFF"},
            {name = "Yellow", val = "#FFFFE040"},
            {name = "Cyan", val = "#FF40E8FF"},
            {name = "Green", val = "#FF70FF70"},
        }
        local color_name = "Custom"
        for _, c in ipairs(colors) do
            if sub_color:find(c.val:sub(4), 1, true) then color_name = c.name break end
        end

        return {
            title = "Subtitle appearance",
            items = {
                {
                    label = string.format("Font size (%d)", utils.round(fs)),
                    kind = "stepper",
                    on_minus = function() mp.commandv("add", "sub-font-size", -3) end,
                    on_plus = function() mp.commandv("add", "sub-font-size", 3) end,
                },
                {
                    label = "Font family",
                    kind = "action",
                    value = sub_font,
                    action = function() cycle_val("sub-font", fonts) end,
                },
                {
                    label = "Text color",
                    kind = "action",
                    value = color_name,
                    action = function() cycle_val("sub-color", colors) end,
                },
                {
                    label = string.format("Vertical pos (%dpx)", utils.round(margin_y)),
                    kind = "stepper",
                    on_minus = function() mp.set_property_number("sub-margin-y", math.max(10, margin_y - 10)) end,
                    on_plus = function() mp.set_property_number("sub-margin-y", math.min(240, margin_y + 10)) end,
                },
                {
                    label = string.format("Sync delay (%.1fs)", delay),
                    kind = "stepper",
                    on_minus = function() mp.commandv("add", "sub-delay", -0.1) end,
                    on_plus = function() mp.commandv("add", "sub-delay", 0.1) end,
                },
                {
                    label = "Reset subtitle style",
                    kind = "action",
                    value = "Default",
                    action = function()
                        mp.set_property("sub-font", "Roboto")
                        mp.set_property_number("sub-font-size", 44)
                        mp.set_property("sub-color", "#FFFFFFFF")
                        mp.set_property_number("sub-margin-y", 58)
                        mp.set_property_number("sub-delay", 0)
                    end,
                },
            }
        }

    elseif view_id == "audio" then
        local delay = mp.get_property_number("audio-delay", 0)
        local items = {
            {
                label = "Volume normalization",
                kind = "toggle",
                checked = has_dynaudnorm(),
                action = function() toggle_dynaudnorm() end,
            },
            {
                label = string.format("Audio delay (%.1fs)", delay),
                kind = "stepper",
                on_minus = function() mp.commandv("add", "audio-delay", -0.1) end,
                on_plus = function() mp.commandv("add", "audio-delay", 0.1) end,
            },
        }
        for _, tr in ipairs(tracks) do
            if tr.type == "audio" then
                table.insert(items, {
                    label = utils.format_track_label(tr, "audio"),
                    kind = "radio",
                    checked = tr.selected,
                    action = function() mp.set_property_number("aid", tr.id) end,
                })
            end
        end
        return {title = "Audio track", items = items}

    elseif view_id == "video" then
        local scale_opt = mp.get_property("scale", "ewa_lanczossharp")
        local hw_opt = mp.get_property("hwdec", "auto-safe")
        local hw_cur = state.hwdec_current or "no"
        local deband_on = mp.get_property_bool("deband", false)
        local deint_on = mp.get_property_bool("deinterlace", false)

        return {
            title = "Video & Quality",
            items = {
                {
                    label = "Deinterlacing",
                    kind = "toggle",
                    checked = deint_on,
                    action = function() mp.commandv("cycle", "deinterlace") end,
                },
                {
                    label = "Debanding (smooth gradients)",
                    kind = "toggle",
                    checked = deband_on,
                    action = function() mp.commandv("cycle", "deband") end,
                },
                {
                    label = "Scaler: EWA Lanczos Sharp",
                    kind = "radio",
                    checked = scale_opt == "ewa_lanczossharp",
                    action = function()
                        mp.set_property("scale", "ewa_lanczossharp")
                        mp.set_property("cscale", "ewa_lanczossharp")
                    end,
                },
                {
                    label = "Scaler: Spline36",
                    kind = "radio",
                    checked = scale_opt == "spline36",
                    action = function()
                        mp.set_property("scale", "spline36")
                        mp.set_property("cscale", "spline36")
                    end,
                },
                {
                    label = "Scaler: Bilinear (Battery)",
                    kind = "radio",
                    checked = scale_opt == "bilinear",
                    action = function()
                        mp.set_property("scale", "bilinear")
                        mp.set_property("cscale", "bilinear")
                    end,
                },
                {
                    label = "HWDEC: Auto-Safe (" .. (hw_cur ~= "" and hw_cur or "off") .. ")",
                    kind = "radio",
                    checked = hw_opt == "auto-safe" or hw_opt == "nvdec",
                    action = function() mp.set_property("hwdec", "auto-safe") end,
                },
                {
                    label = "HWDEC: Software Only",
                    kind = "radio",
                    checked = hw_opt == "no",
                    action = function() mp.set_property("hwdec", "no") end,
                },
            }
        }
    end

    return {title = nil, items = {}}
end

function M.hit(state)
    if not M.open or not M.rect then return false end
    return utils.point_in_rect(state.mouse_x, state.mouse_y, M.rect)
end

function M.toggle()
    if M.open then
        M.close()
    else
        M.open = true
        M.stack = {"main"}
        M.scroll_idx = 0
        M.hovered_idx = nil
        M.selected_idx = nil
    end
end

function M.close()
    M.open = false
    M.hovered_idx = nil
    M.selected_idx = nil
end

function M.go_back()
    if #M.stack > 1 then
        table.remove(M.stack)
        M.scroll_idx = 0
        M.hovered_idx = nil
        M.selected_idx = nil
        return true
    end
    M.close()
    return false
end

local function activate_item(item, click_x, row_rect, state)
    if not item then return end
    if item.kind == "submenu" and item.target then
        table.insert(M.stack, item.target)
        M.scroll_idx = 0
        M.hovered_idx = nil
        M.selected_idx = nil
    elseif item.kind == "stepper" then
        if row_rect and click_x then
            local mid = row_rect.x2 - (row_rect.x2 - row_rect.x1) * 0.24
            if click_x < mid then
                if item.on_minus then item.on_minus() end
            else
                if item.on_plus then item.on_plus() end
            end
        elseif item.on_plus then
            item.on_plus()
        end
    elseif item.action then
        item.action()
        if item.close_on_run then
            M.close()
        end
    end
end

function M.on_mouse_down(state)
    if not M.open then return false end
    local mx, my = state.mouse_x, state.mouse_y
    if not M.rect or not utils.point_in_rect(mx, my, M.rect) then
        M.close()
        return true
    end
    if M.header_rect and utils.point_in_rect(mx, my, M.header_rect) then
        M.go_back()
        return true
    end
    local view_id = M.stack[#M.stack] or "main"
    local view = build_view(view_id, state)
    for _, rr in ipairs(M.row_rects) do
        if utils.point_in_rect(mx, my, rr.rect) then
            activate_item(view.items[rr.idx], mx, rr.rect, state)
            return true
        end
    end
    return true
end

function M.on_wheel(state, delta)
    if not M.open or not M.rect then return false end
    if not utils.point_in_rect(state.mouse_x, state.mouse_y, M.rect) then
        return false
    end
    local view_id = M.stack[#M.stack] or "main"
    local view = build_view(view_id, state)
    local max_scroll = math.max(0, #view.items - M.max_visible)
    M.scroll_idx = utils.clamp(M.scroll_idx - delta, 0, max_scroll)
    return true
end

function M.on_key(key, state)
    if not M.open then return false end
    local view_id = M.stack[#M.stack] or "main"
    local view = build_view(view_id, state)
    local count = #view.items
    if count == 0 then return true end

    if key == "ESC" then
        M.close()
    elseif key == "BS" or key == "LEFT" then
        local cur = M.selected_idx and view.items[M.selected_idx]
        if key == "LEFT" and cur and cur.kind == "stepper" and cur.on_minus then
            cur.on_minus()
        else
            M.go_back()
        end
    elseif key == "UP" then
        M.selected_idx = M.selected_idx and (((M.selected_idx - 2) % count) + 1) or count
        if M.selected_idx <= M.scroll_idx then
            M.scroll_idx = M.selected_idx - 1
        elseif M.selected_idx > M.scroll_idx + M.max_visible then
            M.scroll_idx = M.selected_idx - M.max_visible
        end
    elseif key == "DOWN" then
        M.selected_idx = M.selected_idx and ((M.selected_idx % count) + 1) or 1
        if M.selected_idx > M.scroll_idx + M.max_visible then
            M.scroll_idx = M.selected_idx - M.max_visible
        elseif M.selected_idx <= M.scroll_idx then
            M.scroll_idx = M.selected_idx - 1
        end
    elseif key == "RIGHT" then
        local cur = M.selected_idx and view.items[M.selected_idx]
        if cur and cur.kind == "stepper" and cur.on_plus then
            cur.on_plus()
        elseif cur and cur.kind == "submenu" then
            activate_item(cur, nil, nil, state)
        end
    elseif key == "ENTER" then
        local idx = M.selected_idx or M.hovered_idx
        if idx and view.items[idx] then
            activate_item(view.items[idx], nil, nil, state)
        end
    end
    return true
end

function M.tick(state, dt)
    local changed = false
    local target = M.open and 1 or 0
    if math.abs(M.anim - target) > 0.005 then
        local step = dt * 9
        M.anim = target > M.anim and math.min(1, M.anim + step) or math.max(0, M.anim - step)
        changed = true
    elseif M.anim ~= target then
        M.anim = target
        changed = true
    end

    if M.open and state.mouse_in_window then
        local new_hover = nil
        for _, rr in ipairs(M.row_rects) do
            if utils.point_in_rect(state.mouse_x, state.mouse_y, rr.rect) then
                new_hover = rr.idx
                break
            end
        end
        if new_hover ~= M.hovered_idx then
            M.hovered_idx = new_hover
            changed = true
        end
    end
    return changed
end

function M.render(ass, state, bar_top_y)
    if M.anim <= 0.01 then
        M.rect = nil
        M.row_rects = {}
        M.header_rect = nil
        return
    end

    local op = utils.ease_out_cubic(M.anim)
    local scale = state.scale
    local view_id = M.stack[#M.stack] or "main"
    local view = build_view(view_id, state)
    local items = view.items

    local menu_w = utils.round(math.min(344 * scale, state.display_w - 28 * scale))
    local row_h = utils.round(44 * scale)
    local header_h = view.title and utils.round(48 * scale) or 0
    local pad_y = utils.round(8 * scale)
    local visible_count = math.min(#items, M.max_visible)
    local max_scroll = math.max(0, #items - M.max_visible)
    M.scroll_idx = utils.clamp(M.scroll_idx, 0, max_scroll)

    local menu_h = pad_y * 2 + header_h + visible_count * row_h
    local slide = (1 - op) * utils.round(12 * scale)
    local x2 = state.display_w - utils.round(18 * scale)
    local x1 = x2 - menu_w
    local y2 = bar_top_y - utils.round(26 * scale) + slide
    local y1 = math.max(utils.round(16 * scale), y2 - menu_h)
    y2 = y1 + menu_h

    M.rect = {x1 = x1, y1 = y1, x2 = x2, y2 = y2}
    M.row_rects = {}
    M.header_rect = nil

    -- Outer YouTube-like translucent popover container (matching Screenshots 2 & 3)
    ass_lib.pill(ass, x1, y1, x2, y2, {
        color = "161616",
        opacity = 0.76 * op,
        border = 1.1,
        border_color = "FFFFFF",
        border_opacity = 0.15 * op,
        radius = utils.round(14 * scale),
        shadow_opacity = 0.28 * op,
    })

    local cy = y1 + pad_y
    local fs = math.max(13.5, utils.round(15.5 * scale))
    local val_fs = math.max(12.5, utils.round(14 * scale))
    local pad_x = utils.round(16 * scale)

    -- Submenu Header (< Title) + divider
    if view.title then
        M.header_rect = {x1 = x1, y1 = cy, x2 = x2, y2 = cy + header_h}
        ass_lib.icon(ass, x1 + pad_x + utils.round(8 * scale), cy + header_h / 2, utils.round(20 * scale), "chevron_left", {
            opacity = 0.95 * op,
        })
        ass_lib.text(ass, x1 + pad_x + utils.round(28 * scale), cy + header_h / 2, 4, view.title, {
            size = fs,
            bold = true,
            opacity = op,
            shadow = 0.6,
        })
        ass_lib.rect(ass, x1 + 1, cy + header_h - 1, x2 - 1, cy + header_h, {
            color = "FFFFFF",
            opacity = 0.14 * op,
        })
        cy = cy + header_h
    end

    -- Visible rows
    for slot = 1, visible_count do
        local idx = M.scroll_idx + slot
        local item = items[idx]
        if not item then break end
        local ry1 = cy + (slot - 1) * row_h
        local ry2 = ry1 + row_h
        local rcy = (ry1 + ry2) / 2
        local rr = {x1 = x1 + utils.round(6 * scale), y1 = ry1 + 1, x2 = x2 - utils.round(6 * scale), y2 = ry2 - 1}
        table.insert(M.row_rects, {idx = idx, rect = rr})

        if M.hovered_idx == idx or M.selected_idx == idx then
            ass_lib.rect(ass, rr.x1, rr.y1, rr.x2, rr.y2, {
                color = "FFFFFF",
                opacity = 0.13 * op,
                radius = utils.round(8 * scale),
            })
        end

        local text_x = x1 + pad_x
        if item.icon then
            ass_lib.icon(ass, text_x + utils.round(10 * scale), rcy, utils.round(20 * scale), item.icon, {
                opacity = 0.94 * op,
            })
            text_x = text_x + utils.round(32 * scale)
        elseif item.kind == "radio" then
            if item.checked then
                ass_lib.icon(ass, text_x + utils.round(10 * scale), rcy, utils.round(19 * scale), "check", {
                    opacity = op,
                })
            end
            text_x = text_x + utils.round(28 * scale)
        end

        local right_reserve = utils.round(80 * scale)
        if item.kind == "submenu" or item.kind == "action" then
            right_reserve = utils.round(122 * scale)
        end
        local max_lbl_w = math.max(60, (x2 - pad_x) - text_x - right_reserve)
        local lbl = utils.utf8_truncate(item.label, max_lbl_w, fs, function(s, sz, b)
            return ass_lib.measure_text(s, sz, b)
        end, false)
        ass_lib.text(ass, text_x, rcy, 4, lbl, {
            size = fs,
            opacity = 0.98 * op,
            shadow = 0.6,
        })

        local rx = x2 - pad_x
        if item.kind == "toggle" then
            ass_lib.toggle_switch(
                ass,
                rx - utils.round(18 * scale),
                rcy,
                utils.round(36 * scale),
                utils.round(19 * scale),
                item.checked,
                op,
                state.opts.accent_color
            )
        elseif item.kind == "submenu" then
            ass_lib.icon(ass, rx - utils.round(6 * scale), rcy, utils.round(18 * scale), "chevron_right", {
                opacity = 0.78 * op,
            })
            if item.value and item.value ~= "" then
                local vtxt = utils.utf8_truncate(item.value, utils.round(104 * scale), val_fs, function(s, sz, b)
                    return ass_lib.measure_text(s, sz, b)
                end, false)
                ass_lib.text(ass, rx - utils.round(20 * scale), rcy, 6, vtxt, {
                    size = val_fs,
                    color = "D8D8D8",
                    opacity = 0.90 * op,
                    shadow = 0.5,
                })
            end
        elseif item.kind == "action" and item.value and item.value ~= "" then
            ass_lib.text(ass, rx, rcy, 6, item.value, {
                size = val_fs,
                color = "D8D8D8",
                opacity = 0.90 * op,
                shadow = 0.5,
            })
        elseif item.kind == "stepper" then
            local bw = utils.round(26 * scale)
            local bh = utils.round(24 * scale)
            local plus_x = rx - bw / 2
            local minus_x = plus_x - bw - utils.round(6 * scale)
            ass_lib.pill(ass, minus_x - bw / 2, rcy - bh / 2, minus_x + bw / 2, rcy + bh / 2, {
                color = "2A2A2A", opacity = 0.72 * op, border_opacity = 0.16 * op, radius = 6 * scale,
            })
            ass_lib.text(ass, minus_x, rcy, 5, "-", {size = fs, bold = true, opacity = op})
            ass_lib.pill(ass, plus_x - bw / 2, rcy - bh / 2, plus_x + bw / 2, rcy + bh / 2, {
                color = "2A2A2A", opacity = 0.72 * op, border_opacity = 0.16 * op, radius = 6 * scale,
            })
            ass_lib.text(ass, plus_x, rcy, 5, "+", {size = fs, bold = true, opacity = op})
        end
    end
end

return M
