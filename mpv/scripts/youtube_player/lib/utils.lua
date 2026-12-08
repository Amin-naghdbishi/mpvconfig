-- lib/utils.lua
-- Shared math, formatting, color, text, and mpv helper utilities.

local M = {}

function M.clamp(val, min_v, max_v)
    if val < min_v then return min_v end
    if val > max_v then return max_v end
    return val
end

function M.round(n)
    return math.floor(n + 0.5)
end

function M.lerp(a, b, t)
    return a + (b - a) * t
end

function M.ease_out_cubic(t)
    t = M.clamp(t, 0, 1)
    return 1 - (1 - t) ^ 3
end

function M.ease_in_out_cubic(t)
    t = M.clamp(t, 0, 1)
    if t < 0.5 then
        return 4 * t * t * t
    end
    return 1 - ((-2 * t + 2) ^ 3) / 2
end

function M.point_in_rect(px, py, rect)
    if not rect then return false end
    return px >= rect.x1 and px <= rect.x2 and py >= rect.y1 and py <= rect.y2
end

function M.format_time(sec, total_duration)
    if not sec or sec ~= sec then return "0:00" end
    local negative = sec < 0
    sec = math.abs(math.floor(sec + 0.5))
    local h = math.floor(sec / 3600)
    local m = math.floor((sec % 3600) / 60)
    local s = sec % 60
    local show_hours = h > 0 or (total_duration and total_duration >= 3600)
    local out
    if show_hours then
        out = string.format("%d:%02d:%02d", h, m, s)
    else
        out = string.format("%d:%02d", m, s)
    end
    return negative and ("-" .. out) or out
end

function M.ass_escape(str)
    if str == nil then return "" end
    str = tostring(str)
    str = str:gsub("\\", "\\\\")
    str = str:gsub("{", "\\{")
    str = str:gsub("}", "\\}")
    str = str:gsub("\r\n", " ")
    str = str:gsub("[\r\n]", " ")
    return str
end

-- Convert "RRGGBB" (or "#RRGGBB") to ASS "BBGGRR".
function M.rgb_to_bgr(hex)
    if not hex then return "FFFFFF" end
    hex = hex:gsub("^#", ""):upper()
    if #hex ~= 6 then return "FFFFFF" end
    local r = hex:sub(1, 2)
    local g = hex:sub(3, 4)
    local b = hex:sub(5, 6)
    return b .. g .. r
end

-- Convert 0..1 opacity to ASS hex alpha ("00" opaque, "FF" transparent).
function M.opacity_to_alpha(opacity)
    local a = math.floor((1 - M.clamp(opacity or 1, 0, 1)) * 255 + 0.5)
    return string.format("%02X", a)
end

function M.utf8_char_bytes(str, i)
    local b = str:byte(i)
    if not b then return 1 end
    local rem = #str - i + 1
    if b < 0xC0 then return math.min(rem, 1)
    elseif b < 0xE0 then return math.min(rem, 2)
    elseif b < 0xF0 then return math.min(rem, 3)
    elseif b < 0xF8 then return math.min(rem, 4)
    end
    return math.min(rem, 1)
end

function M.utf8_truncate(str, max_px, size, measure_fn, bold)
    str = tostring(str or "")
    if str == "" or max_px <= 0 then return "" end
    if measure_fn(str, size, bold) <= max_px then
        return str
    end
    local ellipsis = "..."
    local ell_w = measure_fn(ellipsis, size, bold)
    if ell_w >= max_px then return ellipsis end

    local i = 1
    local last_ok = ""
    while i <= #str do
        local step = M.utf8_char_bytes(str, i)
        local candidate = str:sub(1, i + step - 1)
        if measure_fn(candidate, size, bold) + ell_w > max_px then
            break
        end
        last_ok = candidate
        i = i + step
    end
    return last_ok .. ellipsis
end

function M.get_chapter_at(chapters, sec)
    if not chapters or #chapters == 0 or not sec then return nil, nil end
    local found, idx = nil, nil
    for i = #chapters, 1, -1 do
        if sec >= (chapters[i].time or 0) then
            found, idx = chapters[i], i
            break
        end
    end
    if not found then
        return chapters[1], 1
    end
    return found, idx
end

function M.format_track_label(track, kind)
    if not track then return "Off" end
    local parts = {}
    if track.title and track.title ~= "" then
        table.insert(parts, track.title)
    elseif track.lang and track.lang ~= "" then
        table.insert(parts, track.lang:upper())
    else
        table.insert(parts, string.format("%s %d", kind == "sub" and "Track" or "Audio", track.id or 1))
    end
    if track.lang and track.lang ~= "" and track.title and track.title ~= "" then
        if not track.title:lower():find(track.lang:lower(), 1, true) then
            table.insert(parts, "(" .. track.lang:upper() .. ")")
        end
    end
    local meta = {}
    if track.codec and track.codec ~= "" then
        table.insert(meta, track.codec:upper())
    end
    if kind == "audio" and track["demux-channel-count"] then
        table.insert(meta, tostring(track["demux-channel-count"]) .. "ch")
    end
    if track.external then
        table.insert(meta, "Ext")
    end
    if #meta > 0 then
        table.insert(parts, "[" .. table.concat(meta, " ") .. "]")
    end
    return table.concat(parts, " ")
end

function M.table_copy(t)
    local out = {}
    for k, v in pairs(t) do
        out[k] = v
    end
    return out
end

return M
