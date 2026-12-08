-- lib/ass.lua
-- High-level ASS drawing helpers for modern YouTube-inspired frosted UI.

local assdraw = require "mp.assdraw"
local utils = require "lib/utils"
local icons = require "lib/icons"

local M = {
    default_font = "Roboto",
}

local measure_osd = mp.create_osd_overlay("ass-events")
measure_osd.compute_bounds = true
measure_osd.hidden = true

local width_cache = {}
local width_cache_count = 0

function M.set_default_font(font_name)
    if font_name and font_name ~= "" and font_name ~= M.default_font then
        M.default_font = font_name
        M.clear_text_cache()
    end
end

function M.clear_text_cache()
    width_cache = {}
    width_cache_count = 0
end

function M.measure_text(text, size, bold, font)
    text = tostring(text or "")
    if text == "" then return 0 end
    size = math.max(8, utils.round(size or 16))
    font = font or M.default_font or "Roboto"
    bold = bold and true or false
    local key = font .. "|" .. (bold and "1" or "0") .. "|" .. size .. "|" .. text
    if width_cache[key] then
        return width_cache[key]
    end

    local w, h = mp.get_osd_size()
    local measured = nil
    if w and w > 0 and h and h > 0 then
        local a = assdraw.ass_new()
        a:new_event()
        a.text = a.text .. string.format(
            "{\\pos(0,0)\\rDefault\\an7\\blur0\\bord0\\shad0\\q2\\fn%s\\fs%d%s}%s",
            font, size, bold and "\\b1" or "\\b0", utils.ass_escape(text)
        )
        measure_osd.res_x = w
        measure_osd.res_y = h
        measure_osd.data = a.text
        local res = measure_osd:update()
        if res and res.x1 and res.x0 then
            measured = math.max(0, res.x1 - res.x0)
        end
    end

    if not measured then
        measured = #text * size * (bold and 0.56 or 0.52)
    end

    if width_cache_count > 600 then
        M.clear_text_cache()
    end
    width_cache[key] = measured
    width_cache_count = width_cache_count + 1
    return measured
end

function M.rect(ass, x1, y1, x2, y2, opts)
    opts = opts or {}
    local color = utils.rgb_to_bgr(opts.color or "141414")
    local alpha = utils.opacity_to_alpha(opts.opacity ~= nil and opts.opacity or 1)
    local border = opts.border or 0
    local border_color = utils.rgb_to_bgr(opts.border_color or "FFFFFF")
    local border_alpha = utils.opacity_to_alpha(opts.border_opacity ~= nil and opts.border_opacity or 0)
    local blur = opts.blur or 0
    local radius = opts.radius or 0
    local clip = opts.clip or ""

    ass:new_event()
    local tags = string.format(
        "\\pos(0,0)\\rDefault\\an7\\blur%.2f\\bord%.2f\\shad0\\1c&H%s&\\1a&H%s&",
        blur, border, color, alpha
    )
    if border > 0 then
        tags = tags .. string.format("\\3c&H%s&\\3a&H%s&", border_color, border_alpha)
    else
        tags = tags .. "\\3a&HFF&"
    end
    if clip ~= "" then
        tags = tags .. clip
    end
    ass.text = ass.text .. "{" .. tags .. "}"
    ass:draw_start()
    if radius > 0 then
        local r = math.min(radius, (x2 - x1) / 2, (y2 - y1) / 2)
        if r > 0.5 then
            ass:round_rect_cw(x1, y1, x2, y2, r)
        else
            ass:rect_cw(x1, y1, x2, y2)
        end
    else
        ass:rect_cw(x1, y1, x2, y2)
    end
    ass:draw_stop()
end

-- Frosted dark YouTube pill/panel container with subtle glass border.
function M.pill(ass, x1, y1, x2, y2, opts)
    opts = opts or {}
    local r = opts.radius or ((y2 - y1) / 2)
    local opacity = opts.opacity ~= nil and opts.opacity or 0.52
    local border_opacity = opts.border_opacity ~= nil and opts.border_opacity or 0.14
    local bg_color = opts.color or "141414"
    if opts.shadow_opacity and opts.shadow_opacity > 0 then
        M.rect(ass, x1 - 1, y1 + 2, x2 + 1, y2 + 4, {
            color = "000000",
            opacity = opts.shadow_opacity,
            blur = 6,
            radius = r,
        })
    end
    M.rect(ass, x1, y1, x2, y2, {
        color = bg_color,
        opacity = opacity,
        border = opts.border or 1,
        border_color = opts.border_color or "FFFFFF",
        border_opacity = border_opacity,
        radius = r,
    })
end

-- Single-rect Gaussian-blurred vertical gradient scrim (top or bottom).
-- Extending past left/right/outer viewport edges avoids any multi-band overlap
-- seams or horizontal lines across any window size or aspect ratio.
function M.gradient_scrim(ass, x1, y1, x2, y2, direction, max_opacity)
    local span = y2 - y1
    if span <= 0 or not max_opacity or max_opacity <= 0 then return end

    local pad_x = math.max(240, span * 2.2)
    local pad_y = math.max(200, span * 2.2)
    local blur = utils.clamp(span * 0.72, 28, 100)

    local rx1 = x1 - pad_x
    local rx2 = x2 + pad_x
    local ry1, ry2
    if direction == "top" then
        ry1 = y1 - pad_y
        ry2 = y1 + span * 0.24
    else
        ry1 = y2 - span * 0.34
        ry2 = y2 + pad_y
    end

    M.rect(ass, rx1, ry1, rx2, ry2, {
        color = "000000",
        opacity = utils.clamp(max_opacity, 0, 1),
        border = 0,
        blur = blur,
    })
end

function M.text(ass, x, y, align, value, opts)
    opts = opts or {}
    local size = opts.size or 16
    local font = opts.font or M.default_font or "Roboto"
    local color = utils.rgb_to_bgr(opts.color or "FFFFFF")
    local alpha = utils.opacity_to_alpha(opts.opacity ~= nil and opts.opacity or 1)
    local bold = opts.bold and 1 or 0
    local shadow = opts.shadow or 0
    local border = opts.border or 0
    local wrap = opts.wrap ~= nil and opts.wrap or 2
    local clip = opts.clip or ""

    local tags = string.format(
        "\\pos(%.1f,%.1f)\\rDefault\\an%d\\fn%s\\fs%d\\b%d\\q%d\\blur%.2f\\bord%.2f\\shad%.2f\\1c&H%s&\\1a&H%s&",
        x, y, align or 5, font, size, bold, wrap, opts.blur or 0, border, shadow, color, alpha
    )
    if border > 0 then
        tags = tags .. string.format(
            "\\3c&H%s&\\3a&H%s&",
            utils.rgb_to_bgr(opts.border_color or "000000"),
            utils.opacity_to_alpha(opts.border_opacity ~= nil and opts.border_opacity or 0.7)
        )
    end
    if shadow > 0 then
        tags = tags .. string.format(
            "\\4c&H%s&\\4a&H%s&",
            utils.rgb_to_bgr(opts.shadow_color or "000000"),
            utils.opacity_to_alpha(opts.shadow_opacity ~= nil and opts.shadow_opacity or 0.55)
        )
    end
    if clip ~= "" then
        tags = tags .. clip
    end

    ass:new_event()
    ass.text = ass.text .. "{" .. tags .. "}" .. utils.ass_escape(value)
end

function M.icon(ass, x, y, size, name, opts)
    opts = opts or {}
    local path = icons[name] or name
    if not path then return end
    local scale = (size / 24) * 100
    local color = utils.rgb_to_bgr(opts.color or "FFFFFF")
    local alpha = utils.opacity_to_alpha(opts.opacity ~= nil and opts.opacity or 1)
    local rot = opts.rotate or 0

    local tags = string.format(
        "\\pos(%.1f,%.1f)\\rDefault\\an5\\bord0\\shad0\\fscx%.2f\\fscy%.2f\\1c&H%s&\\1a&H%s&",
        x, y, scale, scale, color, alpha
    )
    if rot ~= 0 then
        tags = tags .. string.format("\\frz%.2f", rot)
    end
    if opts.clip then
        tags = tags .. opts.clip
    end

    ass:new_event()
    ass.text = ass.text .. "{" .. tags .. "}" .. path
end

function M.toggle_switch(ass, cx, cy, w, h, enabled, opacity, accent_color)
    local r = h / 2
    local x1, y1, x2, y2 = cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2
    local track_color = enabled and (accent_color or "FFFFFF") or "FFFFFF"
    local track_op = (enabled and 0.88 or 0.28) * (opacity or 1)
    M.rect(ass, x1, y1, x2, y2, {
        color = track_color,
        opacity = track_op,
        radius = r,
    })
    local thumb_r = r - 2.5
    local thumb_x = enabled and (x2 - r) or (x1 + r)
    M.rect(ass, thumb_x - thumb_r, cy - thumb_r, thumb_x + thumb_r, cy + thumb_r, {
        color = "FFFFFF",
        opacity = opacity or 1,
        radius = thumb_r,
    })
end

function M.tooltip(ass, anchor_x, anchor_y, text, scale, opacity, max_w)
    if not text or text == "" then return end
    local font_size = math.max(13, utils.round(14.5 * scale))
    local pad_x = utils.round(12 * scale)
    local pad_y = utils.round(6 * scale)
    local tw = M.measure_text(text, font_size, true)
    local w = tw + pad_x * 2
    local h = font_size + pad_y * 2
    local margin = utils.round(12 * scale)
    local cx = utils.clamp(anchor_x, margin + w / 2, (max_w or 1920) - margin - w / 2)
    local y2 = anchor_y
    local y1 = y2 - h
    M.pill(ass, cx - w / 2, y1, cx + w / 2, y2, {
        color = "141414",
        opacity = 0.76 * (opacity or 1),
        border_opacity = 0.14 * (opacity or 1),
        radius = utils.round(8 * scale),
        shadow_opacity = 0.22 * (opacity or 1),
    })
    M.text(ass, cx, (y1 + y2) / 2, 5, text, {
        size = font_size,
        bold = true,
        opacity = opacity or 1,
        shadow = 0.6,
    })
end

return M
