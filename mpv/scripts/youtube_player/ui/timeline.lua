-- ui/timeline.lua
-- YouTube-style timeline with buffered ranges, chapter markers,
-- strict hit-testing, smooth 60fps click/drag seeking, and thumbfast preview.

local utils = require "lib/utils"
local ass_lib = require "lib/ass"
local thumbs = require "lib/thumbs"

local M = {
    rect = nil,           -- visual track rect {x1, y1, x2, y2}
    hitbox = nil,         -- strictly bounded interactive rect above controls
    hover_anim = 0,       -- 0..1 smooth thickness growth
    dragging = false,
    drag_time = nil,      -- live scrubbed timestamp for zero-lag scrubber UI
    drag_was_paused = false,
    last_seek_ts = 0,
    last_drag_x = nil,
}

function M.update_layout(state, bar_top_y)
    local scale = state.scale
    local margin_x = utils.round(18 * scale)
    local x1 = margin_x
    local x2 = math.max(x1 + 40, state.display_w - margin_x)
    local h_rest = (state.opts.timeline_height or 3.5) * scale
    local h_hover = (state.opts.timeline_height_hover or 6.5) * scale
    local h = utils.lerp(h_rest, h_hover, M.hover_anim)
    local cy = bar_top_y - utils.round(15 * scale)

    M.rect = {
        x1 = x1,
        x2 = x2,
        y1 = cy - h / 2,
        y2 = cy + h / 2,
        cy = cy,
        w = x2 - x1,
        h = h,
    }

    -- Strict disjoint hitbox: guaranteed at least 4px above bar_top_y
    local pad_top = utils.round(12 * scale)
    local max_y2 = bar_top_y - utils.round(4 * scale)
    local pad_bot = math.min(utils.round(10 * scale), math.max(4, max_y2 - cy))
    M.hitbox = {
        x1 = x1 - 4,
        x2 = x2 + 4,
        y1 = cy - pad_top,
        y2 = cy + pad_bot,
    }
end

function M.hit(state)
    if not M.hitbox or not state.duration or state.duration <= 0 then
        return false
    end
    if not state.mouse_in_window then return false end
    return utils.point_in_rect(state.mouse_x, state.mouse_y, M.hitbox)
end

function M.is_hovered(state)
    if not M.hitbox or not state.duration or state.duration <= 0 then
        return false
    end
    if M.dragging then return true end
    if state.menu_open or state.panel_open or state.controls_hovered then
        return false
    end
    return M.hit(state)
end

function M.time_at_x(state, mx)
    if not M.rect or not state.duration or state.duration <= 0 then
        return 0
    end
    local frac = utils.clamp((mx - M.rect.x1) / M.rect.w, 0, 1)
    return frac * state.duration
end

function M.on_mouse_down(state)
    -- Strict bounds check: never capture clicks outside the timeline hitbox
    if not M.hit(state) then
        return false
    end
    M.dragging = true
    M.drag_was_paused = state.paused and true or false
    M.last_drag_x = state.mouse_x
    M.last_seek_ts = mp.get_time()
    local target = M.time_at_x(state, state.mouse_x)
    M.drag_time = target
    mp.set_property_native("pause", true)
    mp.commandv("seek", target, "absolute+exact")
    return true
end

function M.on_mouse_move(state)
    if not M.dragging or not state.duration or state.duration <= 0 then return end
    local target = M.time_at_x(state, state.mouse_x)
    M.drag_time = target

    local now = mp.get_time()
    local dt = now - M.last_seek_ts
    -- Throttle demuxer seek calls to ~33Hz during drag while keeping UI 60fps
    if dt < 0.03 then return end

    local dx = math.abs(state.mouse_x - (M.last_drag_x or state.mouse_x))
    M.last_drag_x = state.mouse_x
    M.last_seek_ts = now

    local vel_sec_per_s = (dx / math.max(1, M.rect.w)) * state.duration / math.max(0.01, dt)
    local mode = (vel_sec_per_s > 25) and "absolute+keyframes" or "absolute+exact"
    mp.commandv("seek", target, mode)
end

function M.on_mouse_up(state)
    if not M.dragging then return end
    local target = M.drag_time
    if not target and state.duration and state.duration > 0 then
        target = M.time_at_x(state, state.mouse_x)
    end
    M.dragging = false
    M.drag_time = nil
    if target and state.duration and state.duration > 0 then
        mp.commandv("seek", target, "absolute+exact")
    end
    mp.set_property_native("pause", M.drag_was_paused)
end

function M.on_wheel(state, delta)
    local step = (state.opts.wheel_seek_step or 5) * delta
    mp.commandv("seek", step)
    if state.trigger_seek_feedback then
        state.trigger_seek_feedback(step)
    end
end

function M.tick(state, dt)
    local hovered = M.is_hovered(state)
    local target = hovered and 1 or 0
    if math.abs(M.hover_anim - target) > 0.005 then
        local speed = dt * 12
        if target > M.hover_anim then
            M.hover_anim = math.min(1, M.hover_anim + speed)
        else
            M.hover_anim = math.max(0, M.hover_anim - speed)
        end
        return true
    end
    M.hover_anim = target
    return false
end

function M.render(ass, state, opacity)
    if not M.rect or opacity <= 0.01 then
        thumbs.hide()
        return
    end

    local r = M.rect
    local scale = state.scale
    local dur = state.duration or 0
    local pos = (M.dragging and M.drag_time ~= nil) and M.drag_time or (state.time_pos or 0)
    local frac = (dur > 0) and utils.clamp(pos / dur, 0, 1) or 0
    local accent = state.opts.accent_color or "FF0033"
    local track_r = r.h / 2

    -- 1. Unplayed background track
    ass_lib.rect(ass, r.x1, r.y1, r.x2, r.y2, {
        color = "FFFFFF",
        opacity = 0.24 * opacity,
        radius = track_r,
    })

    -- 2. Buffered / seekable ranges
    if state.opts.timeline_buffered and dur > 0 and state.cache_ranges then
        for _, range in ipairs(state.cache_ranges) do
            local s_frac = utils.clamp((range.start or 0) / dur, 0, 1)
            local e_frac = utils.clamp((range["end"] or 0) / dur, 0, 1)
            if e_frac > s_frac then
                local bx1 = r.x1 + r.w * s_frac
                local bx2 = r.x1 + r.w * e_frac
                ass_lib.rect(ass, bx1, r.y1, bx2, r.y2, {
                    color = "FFFFFF",
                    opacity = 0.44 * opacity,
                    radius = track_r,
                })
            end
        end
    end

    -- 3. Played portion (YouTube red)
    local play_x = r.x1 + r.w * frac
    if play_x > r.x1 + 1 then
        ass_lib.rect(ass, r.x1, r.y1, play_x, r.y2, {
            color = accent,
            opacity = 0.98 * opacity,
            radius = track_r,
        })
    end

    -- 4. Hover preview highlight
    local hovered = M.is_hovered(state) and dur > 0
    if hovered then
        local hx = utils.clamp(state.mouse_x, r.x1, r.x2)
        if hx > play_x then
            ass_lib.rect(ass, play_x, r.y1, hx, r.y2, {
                color = "FFFFFF",
                opacity = 0.35 * opacity,
            })
        end
        ass_lib.rect(ass, hx - 1, r.y1 - 1, hx + 1, r.y2 + 1, {
            color = "FFFFFF",
            opacity = 0.85 * opacity,
        })
    end

    -- 5. Chapter segment markers
    if state.opts.timeline_chapters and dur > 0 and state.chapters and #state.chapters > 1 then
        for i = 2, #state.chapters do
            local ct = state.chapters[i].time
            if ct and ct > 0 and ct < dur then
                local cx = r.x1 + r.w * (ct / dur)
                ass_lib.rect(ass, cx - 1.2, r.y1 - 0.5, cx + 1.2, r.y2 + 0.5, {
                    color = "101010",
                    opacity = 0.86 * opacity,
                })
            end
        end
    end

    -- 6. Playhead scrubber dot
    if dur > 0 then
        local dot_r = utils.lerp(5.8 * scale, 8.2 * scale, M.hover_anim)
        if M.dragging then
            ass_lib.rect(ass, play_x - dot_r * 1.65, r.cy - dot_r * 1.65, play_x + dot_r * 1.65, r.cy + dot_r * 1.65, {
                color = accent,
                opacity = 0.28 * opacity,
                radius = dot_r * 1.65,
            })
        end
        ass_lib.rect(ass, play_x - dot_r, r.cy - dot_r, play_x + dot_r, r.cy + dot_r, {
            color = accent,
            opacity = opacity,
            radius = dot_r,
        })
    end

    -- 7. Hover Timestamp Pill + Chapter Title + Actual Video Thumbnail (thumbfast)
    if hovered then
        local hx = utils.clamp(state.mouse_x, r.x1, r.x2)
        local hover_sec = M.time_at_x(state, hx)
        local time_str = utils.format_time(hover_sec, dur)
        local time_fs = math.max(13, utils.round(14.5 * scale))
        local time_w = ass_lib.measure_text(time_str, time_fs, true) + utils.round(20 * scale)
        local time_h = time_fs + utils.round(10 * scale)
        local margin = utils.round(14 * scale)

        local has_thumb = thumbs.is_available()
        local tw, th = thumbs.get_dimensions()

        local time_cy = r.y1 - utils.round(13 * scale) - time_h / 2
        local time_cx = utils.clamp(hx, margin + time_w / 2, state.display_w - margin - time_w / 2)

        if has_thumb and tw > 0 and th > 0 then
            local pad = utils.round(2 * scale)
            local gap = utils.round(8 * scale)
            local thumb_x = utils.round(utils.clamp(
                hx - tw / 2,
                margin + pad,
                state.display_w - margin - tw - pad
            ))
            local thumb_y = utils.round(math.max(
                margin + pad,
                (time_cy - time_h / 2) - gap - th - pad
            ))

            time_cx = utils.clamp(
                thumb_x + tw / 2,
                margin + time_w / 2,
                state.display_w - margin - time_w / 2
            )

            local card_r = (state.opts.thumb_rounded and (state.opts.thumb_radius or 10) or 2) + pad
            ass_lib.pill(ass, thumb_x - pad, thumb_y - pad, thumb_x + tw + pad, thumb_y + th + pad, {
                color = "141414",
                opacity = 0.80 * opacity,
                border = 1.2,
                border_color = "FFFFFF",
                border_opacity = 0.22 * opacity,
                radius = card_r,
                shadow_opacity = 0.28 * opacity,
            })

            thumbs.request(hover_sec, dur, thumb_x, thumb_y, state.script_name)

            if state.chapters and #state.chapters > 0 then
                local ch = utils.get_chapter_at(state.chapters, hover_sec)
                if ch and ch.title and ch.title ~= "" then
                    local ch_fs = math.max(13, utils.round(14 * scale))
                    local ch_text = utils.utf8_truncate(ch.title, math.max(tw + 40 * scale, 240 * scale), ch_fs, function(s, sz, b)
                        return ass_lib.measure_text(s, sz, b)
                    end, true)
                    local ch_w = ass_lib.measure_text(ch_text, ch_fs, true) + utils.round(18 * scale)
                    local ch_h = ch_fs + utils.round(8 * scale)
                    local ch_cx = utils.clamp(thumb_x + tw / 2, margin + ch_w / 2, state.display_w - margin - ch_w / 2)
                    local ch_y2 = math.max(margin + ch_h, thumb_y - pad - utils.round(6 * scale))
                    local ch_y1 = ch_y2 - ch_h
                    ass_lib.pill(ass, ch_cx - ch_w / 2, ch_y1, ch_cx + ch_w / 2, ch_y2, {
                        color = "141414",
                        opacity = 0.74 * opacity,
                        border_opacity = 0.14 * opacity,
                        radius = utils.round(8 * scale),
                    })
                    ass_lib.text(ass, ch_cx, (ch_y1 + ch_y2) / 2, 5, ch_text, {
                        size = ch_fs,
                        bold = true,
                        opacity = opacity,
                        shadow = 0.6,
                    })
                end
            end
        else
            thumbs.hide()
            if state.chapters and #state.chapters > 0 then
                local ch = utils.get_chapter_at(state.chapters, hover_sec)
                if ch and ch.title and ch.title ~= "" then
                    local ch_fs = math.max(13, utils.round(14 * scale))
                    local ch_text = utils.utf8_truncate(ch.title, 280 * scale, ch_fs, function(s, sz, b)
                        return ass_lib.measure_text(s, sz, b)
                    end, true)
                    local ch_w = ass_lib.measure_text(ch_text, ch_fs, true) + utils.round(18 * scale)
                    local ch_h = ch_fs + utils.round(8 * scale)
                    local ch_cx = utils.clamp(time_cx, margin + ch_w / 2, state.display_w - margin - ch_w / 2)
                    local ch_y2 = (time_cy - time_h / 2) - utils.round(6 * scale)
                    ass_lib.pill(ass, ch_cx - ch_w / 2, ch_y2 - ch_h, ch_cx + ch_w / 2, ch_y2, {
                        color = "141414",
                        opacity = 0.74 * opacity,
                        border_opacity = 0.14 * opacity,
                        radius = utils.round(8 * scale),
                    })
                    ass_lib.text(ass, ch_cx, ch_y2 - ch_h / 2, 5, ch_text, {
                        size = ch_fs,
                        bold = true,
                        opacity = opacity,
                        shadow = 0.6,
                    })
                end
            end
        end

        ass_lib.pill(ass, time_cx - time_w / 2, time_cy - time_h / 2, time_cx + time_w / 2, time_cy + time_h / 2, {
            color = "141414",
            opacity = 0.74 * opacity,
            border_opacity = 0.14 * opacity,
            radius = time_h / 2,
        })
        ass_lib.text(ass, time_cx, time_cy, 5, time_str, {
            size = time_fs,
            bold = true,
            opacity = opacity,
            shadow = 0.6,
        })
    else
        thumbs.hide()
    end
end

return M
