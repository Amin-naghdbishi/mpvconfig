-- ui/feedback.lua
-- Visual feedback overlays:
-- - Center play/pause expanding translucent flash
-- - Left/Right YouTube seek ripple (-10s / +10s)
-- - Top-center pill toast (Volume, Mute, Speed, Subtitles, Screenshot)
-- - Clean idle welcome screen when no file is loaded

local utils = require "lib/utils"
local ass_lib = require "lib/ass"

local M = {
    pp_anim = nil,
    seek_anim = nil,
    toast = nil,
}

function M.trigger_playpause(paused)
    M.pp_anim = {
        start_ts = mp.get_time(),
        duration = 0.44,
        icon = paused and "pause" or "play",
    }
end

function M.trigger_seek(delta)
    local now = mp.get_time()
    local side = delta < 0 and "left" or "right"
    local accum = delta
    if M.seek_anim and M.seek_anim.side == side and (now - M.seek_anim.start_ts) < 0.7 then
        accum = M.seek_anim.accum + delta
    end
    M.seek_anim = {
        start_ts = now,
        duration = 0.55,
        accum = accum,
        side = side,
    }
end

function M.trigger_toast(text, icon)
    M.toast = {
        start_ts = mp.get_time(),
        duration = 1.15,
        text = text,
        icon = icon,
    }
end

function M.is_animating()
    local now = mp.get_time()
    if M.pp_anim and (now - M.pp_anim.start_ts) < M.pp_anim.duration then return true end
    if M.seek_anim and (now - M.seek_anim.start_ts) < M.seek_anim.duration then return true end
    if M.toast and (now - M.toast.start_ts) < M.toast.duration then return true end
    return false
end

function M.render(ass, state)
    local now = mp.get_time()
    local scale = state.scale
    local w, h = state.display_w, state.display_h

    -- 1. Idle Welcome Screen
    if state.idle and state.opts.idle_screen then
        local cx, cy = w / 2, h / 2
        local bw, bh = utils.round(80 * scale), utils.round(56 * scale)
        ass_lib.pill(ass, cx - bw / 2, cy - bh / 2 - utils.round(20 * scale), cx + bw / 2, cy + bh / 2 - utils.round(20 * scale), {
            color = state.opts.accent_color or "FF0033",
            opacity = 0.92,
            border_opacity = 0.15,
            radius = utils.round(14 * scale),
            shadow_opacity = 0.35,
        })
        ass_lib.icon(ass, cx + 2, cy - utils.round(20 * scale), utils.round(32 * scale), "play", {opacity = 1})
        ass_lib.text(ass, cx, cy + utils.round(36 * scale), 5, "Drop video files or URLs to play", {
            size = utils.round(18 * scale), bold = true, color = "EDEDED", opacity = 0.92,
        })
        ass_lib.text(ass, cx, cy + utils.round(62 * scale), 5, "Press ? for keyboard shortcuts  •  G for settings", {
            size = utils.round(14 * scale), color = "A8A8A8", opacity = 0.88,
        })
    end

    -- 2. Center Play/Pause Ripple
    if M.pp_anim then
        local t = (now - M.pp_anim.start_ts) / M.pp_anim.duration
        if t < 1 then
            local ease = utils.ease_out_cubic(t)
            local op = (1 - t) * 0.92
            local r = utils.lerp(26 * scale, 44 * scale, ease)
            local cx, cy = w / 2, h / 2
            ass_lib.rect(ass, cx - r, cy - r, cx + r, cy + r, {
                color = "141414",
                opacity = 0.56 * op,
                radius = r,
            })
            local isz = utils.lerp(26 * scale, 36 * scale, ease)
            ass_lib.icon(ass, cx, cy, isz, M.pp_anim.icon, {opacity = op})
        else
            M.pp_anim = nil
        end
    end

    -- 3. Left/Right Seek Ripple (-10s / +10s)
    if M.seek_anim then
        local t = (now - M.seek_anim.start_ts) / M.seek_anim.duration
        if t < 1 then
            local op = (1 - t) * 0.95
            local is_left = (M.seek_anim.side == "left")
            local cx = is_left and (w * 0.22) or (w * 0.78)
            local cy = h / 2
            local r = utils.round(45 * scale)
            ass_lib.rect(ass, cx - r, cy - r, cx + r, cy + r, {
                color = "141414",
                opacity = 0.54 * op,
                radius = r,
            })
            ass_lib.icon(ass, cx, cy - utils.round(9 * scale), utils.round(25 * scale), is_left and "skipback" or "skipfrwd", {
                opacity = op,
            })
            local lbl = string.format("%+ds", utils.round(M.seek_anim.accum))
            ass_lib.text(ass, cx, cy + utils.round(17 * scale), 5, lbl, {
                size = utils.round(15 * scale), bold = true, opacity = op, shadow = 0.6,
            })
        else
            M.seek_anim = nil
        end
    end

    -- 4. Top-Center Pill Toast
    if M.toast then
        local t = (now - M.toast.start_ts) / M.toast.duration
        if t < 1 then
            local fade = (t < 0.15) and (t / 0.15) or ((t > 0.75) and ((1 - t) / 0.25) or 1)
            local fs = math.max(13.5, utils.round(15.5 * scale))
            local tw = ass_lib.measure_text(M.toast.text, fs, true)
            local icon_pad = M.toast.icon and utils.round(26 * scale) or 0
            local pw = tw + icon_pad + utils.round(30 * scale)
            local ph = fs + utils.round(16 * scale)
            local px1 = (w - pw) / 2
            local py1 = utils.round(22 * scale)
            ass_lib.pill(ass, px1, py1, px1 + pw, py1 + ph, {
                color = "141414",
                opacity = 0.74 * fade,
                border_opacity = 0.15 * fade,
                radius = ph / 2,
                shadow_opacity = 0.22 * fade,
            })
            local tx = w / 2 + icon_pad / 2
            if M.toast.icon then
                ass_lib.icon(ass, px1 + utils.round(22 * scale), py1 + ph / 2, utils.round(19 * scale), M.toast.icon, {
                    opacity = fade,
                })
            end
            ass_lib.text(ass, tx, py1 + ph / 2, 5, M.toast.text, {
                size = fs, bold = true, opacity = fade, shadow = 0.6,
            })
        else
            M.toast = nil
        end
    end
end

return M
