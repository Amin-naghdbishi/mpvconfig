-- scripts/youtube_player/main.lua
-- Ultimate YouTube-Inspired MPV Player UI
-- Coordinates state, animations, thumbfast integration, strict input routing, and rendering.

local script_dir = mp.get_script_directory()
if script_dir and script_dir ~= "" then
    package.path = script_dir .. "/?.lua;" .. script_dir .. "/?/init.lua;" .. package.path
end

local assdraw = require "mp.assdraw"
local mp_opt = require "mp.options"
local utils = require "lib/utils"
local ass_lib = require "lib/ass"
local thumbs = require "lib/thumbs"
local dialogs = require "lib/dialogs"
local playlist_mgr = require "lib/playlist_mgr"
local screenshot = require "lib/screenshot"
local timeline = require "ui/timeline"
local controls = require "ui/controls"
local menu = require "ui/menu"
local panels = require "ui/panels"
local feedback = require "ui/feedback"

local opts = {
    scale = 1.0,
    scale_fullscreen = 1.12,
    font = "Roboto",
    accent_color = "FF0033",
    hide_timeout = 2200,
    fade_duration = 160,
    show_on_pause = false,
    show_title = true,
    show_remaining = false,
    wheel_action = "volume",
    wheel_volume_step = 5,
    wheel_seek_step = 5,
    dblclick_delay = 200,
    timeline_height = 3.5,
    timeline_height_hover = 6.5,
    timeline_buffered = true,
    timeline_chapters = true,
    thumb_rounded = true,
    thumb_radius = 10,
    thumb_cache_size = 64,
    pip_window_scale = 0.35,
    idle_screen = true,
    auto_load_folder = true,
    prev_restart_threshold = 5,
    screenshot_dir = "/home/stitch/Pictures/Screenshots",
}

local state = {
    script_name = mp.get_script_name(),
    opts = opts,
    display_w = 1280,
    display_h = 720,
    hidpi_scale = 1.0,
    scale = 1.0,
    mouse_x = -1,
    mouse_y = -1,
    mouse_in_window = false,
    last_activity = 0,
    ui_opacity = 0,
    time_pos = 0,
    duration = 0,
    paused = false,
    eof_reached = false,
    volume = 100,
    muted = false,
    speed = 1.0,
    title = "",
    fullscreen = false,
    idle = true,
    tracks = {},
    sub_visible = true,
    sid = "auto",
    aid = "auto",
    sub_count = 0,
    active_sub_label = nil,
    active_audio_label = "Default",
    chapters = {},
    playlist = {},
    playlist_count = 0,
    cache_ranges = nil,
    hwdec_current = "no",
    is_hd = false,
    is_4k = false,
    show_remaining = false,
    menu_open = false,
    panel_open = false,
    controls_hovered = false,
    timeline_hovered = false,
    pip_active = false,
    pip_restore = nil,
}

local osd = mp.create_osd_overlay("ass-events")
local tick_timer = nil
local last_tick_ts = mp.get_time()
local down_target = nil
local click_timer = nil
local menu_keys_active = false
local current_drag_blocked = nil

local function apply_options()
    state.show_remaining = opts.show_remaining and true or false
    ass_lib.set_default_font(opts.font)
    thumbs.configure(opts)
end

mp_opt.read_options(opts, "youtube_player", function()
    apply_options()
    ass_lib.clear_text_cache()
end)
apply_options()

if mp.get_property_native("osc") then
    mp.set_property_native("osc", false)
end

local function update_scale()
    local w, h = mp.get_osd_size()
    if not w or w <= 0 or not h or h <= 0 then return end
    if w ~= state.display_w or h ~= state.display_h then
        state.display_w = w
        state.display_h = h
        ass_lib.clear_text_cache()
    end
    local base = (state.hidpi_scale or 1.0) * (state.fullscreen and opts.scale_fullscreen or opts.scale)
    local small_win = math.min(1.0, math.max(0.65, h / 540))
    state.scale = base * small_win
end

local function wake_ui()
    if tick_timer and not tick_timer:is_enabled() then
        last_tick_ts = mp.get_time()
        tick_timer:resume()
    end
end

local function bump_activity()
    state.last_activity = mp.get_time()
    wake_ui()
end

state.trigger_playpause_feedback = function()
    local paused_after = not state.paused
    feedback.trigger_playpause(paused_after)
    bump_activity()
end

state.trigger_seek_feedback = function(delta)
    feedback.trigger_seek(delta)
    bump_activity()
end

state.trigger_volume_feedback = function()
    local vol = mp.get_property_number("volume", state.volume)
    local muted = mp.get_property_bool("mute", state.muted)
    local icon = (muted or vol <= 0) and "volume_mute" or (vol < 50 and "volume_medium" or "volume_high")
    local msg = muted and "Muted" or string.format("%d%%", utils.round(vol))
    feedback.trigger_toast(msg, icon)
    wake_ui()
end

state.trigger_sub_feedback = function()
    local vis = mp.get_property_bool("sub-visibility", state.sub_visible)
    feedback.trigger_toast(vis and "Subtitles: On" or "Subtitles: Off", "subtitles")
    wake_ui()
end

state.trigger_pill_toast = function(text, icon)
    feedback.trigger_toast(text, icon)
    wake_ui()
end

state.toggle_menu = function()
    panels.close_drawer()
    panels.shortcuts_open = false
    menu.toggle()
    bump_activity()
end

state.toggle_panel = function(tab)
    menu.close()
    panels.shortcuts_open = false
    panels.toggle_drawer(tab)
    bump_activity()
end

state.toggle_stats = function()
    panels.toggle_stats()
    wake_ui()
end

state.toggle_shortcuts = function()
    menu.close()
    panels.close_drawer()
    panels.toggle_shortcuts()
    bump_activity()
end

state.toggle_pip = function()
    if state.pip_active then
        if state.pip_restore then
            mp.set_property_bool("ontop", state.pip_restore.ontop)
            mp.set_property_bool("border", state.pip_restore.border)
            mp.set_property_number("window-scale", state.pip_restore.window_scale)
            state.pip_restore = nil
        else
            mp.set_property_bool("ontop", false)
            mp.set_property_bool("border", true)
            mp.set_property_number("window-scale", 1.0)
        end
        state.pip_active = false
        feedback.trigger_toast("Picture-in-Picture: Off", "pip")
    else
        if state.fullscreen then
            mp.set_property_bool("fullscreen", false)
        end
        state.pip_restore = {
            ontop = mp.get_property_bool("ontop", false),
            border = mp.get_property_bool("border", true),
            window_scale = mp.get_property_number("window-scale", 1.0),
        }
        mp.set_property_bool("ontop", true)
        mp.set_property_bool("border", false)
        mp.set_property_number("window-scale", opts.pip_window_scale or 0.35)
        state.pip_active = true
        feedback.trigger_toast("Picture-in-Picture: On", "pip")
    end
    bump_activity()
end

local function update_menu_keybindings(active)
    if active == menu_keys_active then return end
    menu_keys_active = active
    local nav_keys = {"UP", "DOWN", "LEFT", "RIGHT", "ENTER", "ESC", "BS"}
    if active then
        for _, k in ipairs(nav_keys) do
            mp.add_forced_key_binding(k, "yt_nav_" .. k, function()
                if menu.open then
                    menu.on_key(k, state)
                elseif k == "ESC" then
                    panels.close_modals()
                end
                bump_activity()
            end)
        end
    else
        for _, k in ipairs(nav_keys) do
            mp.remove_key_binding("yt_nav_" .. k)
        end
    end
end

local function refresh_mouse()
    local mp_pos = mp.get_property_native("mouse-pos")
    if type(mp_pos) == "table" and mp_pos.x and mp_pos.y then
        state.mouse_x = mp_pos.x
        state.mouse_y = mp_pos.y
        if mp_pos.hover ~= nil then
            state.mouse_in_window = mp_pos.hover
        end
        return
    end
    local mx, my = mp.get_mouse_pos()
    if mx and my then
        state.mouse_x = mx
        state.mouse_y = my
    end
end

local function cancel_pending_click()
    if click_timer then
        click_timer:kill()
        click_timer = nil
    end
end

local function sync_hover_flags()
    state.menu_open = menu.open
    state.panel_open = panels.drawer_open
    if state.mouse_in_window and not state.idle and state.ui_opacity > 0.05 then
        state.controls_hovered = controls.hit_any(state.mouse_x, state.mouse_y)
    else
        state.controls_hovered = false
    end
    state.timeline_hovered = timeline.is_hovered(state)
end

local function is_over_ui_or_dragging()
    if timeline.dragging or controls.vol_dragging or down_target == "controls" or down_target == "timeline" then
        return true
    end
    if menu.open or panels.any_modal_open() then
        return true
    end
    if not state.idle and state.ui_opacity > 0.05 and state.mouse_in_window then
        if controls.hit_any(state.mouse_x, state.mouse_y) or timeline.hit(state) then
            return true
        end
    end
    return false
end

local function on_left_dbl()
    cancel_pending_click()
    refresh_mouse()
    sync_hover_flags()
    if menu.open or panels.any_modal_open() then return end
    if controls.hit_any(state.mouse_x, state.mouse_y) or timeline.hit(state) then
        return
    end
    mp.commandv("cycle", "fullscreen")
    bump_activity()
end

local function update_mouse_binding_mode()
    if not mp.set_key_bindings or not mp.enable_key_bindings then return end
    local block_drag = is_over_ui_or_dragging()
    if block_drag == current_drag_blocked then return end
    current_drag_blocked = block_drag
    if block_drag then
        -- Prevent VO window dragging & double-click fullscreen while interacting with UI
        mp.enable_key_bindings("yt_mbtn_left", "")
        mp.set_key_bindings({{"MBTN_LEFT_DBL", "ignore"}}, "yt_mbtn_left_dbl", "force")
        mp.enable_key_bindings("yt_mbtn_left_dbl", "")
    else
        mp.enable_key_bindings("yt_mbtn_left", "allow-vo-dragging+allow-hide-cursor")
        mp.set_key_bindings({{"MBTN_LEFT_DBL", on_left_dbl}}, "yt_mbtn_left_dbl", "force")
        mp.enable_key_bindings("yt_mbtn_left_dbl", "allow-vo-dragging+allow-hide-cursor")
    end
end

local function should_show_controls(now)
    if state.idle then return false end
    if menu.open or panels.drawer_open or panels.shortcuts_open then return true end
    if timeline.dragging or controls.vol_dragging then return true end
    if timeline.is_hovered(state) then return true end
    if state.mouse_in_window and controls.hit_any(state.mouse_x, state.mouse_y) then return true end
    if opts.show_on_pause and state.paused then return true end
    if (opts.hide_timeout or 0) <= 0 then return true end
    return (now - state.last_activity) < (opts.hide_timeout / 1000)
end

local function render_frame()
    update_scale()
    controls.update_layout(state)
    timeline.update_layout(state, controls.bar_top_y)
    sync_hover_flags()
    update_menu_keybindings(menu.open or panels.any_modal_open())
    update_mouse_binding_mode()

    local ass = assdraw.ass_new()

    if state.ui_opacity > 0.01 and not state.idle then
        local op = utils.ease_out_cubic(state.ui_opacity)
        controls.render(ass, state, op)
        timeline.render(ass, state, op)
    else
        thumbs.hide()
    end

    menu.render(ass, state, controls.bar_top_y)
    panels.render_drawer(ass, state, controls.bar_top_y)
    panels.render_stats(ass, state)
    panels.render_shortcuts(ass, state)
    feedback.render(ass, state)

    if osd.res_x ~= state.display_w or osd.res_y ~= state.display_h or osd.data ~= ass.text then
        osd.res_x = state.display_w
        osd.res_y = state.display_h
        osd.data = ass.text
        osd:update()
    end
end

local function on_tick()
    local now = mp.get_time()
    local dt = utils.clamp(now - last_tick_ts, 0.001, 0.1)
    last_tick_ts = now

    local want_visible = should_show_controls(now)
    local target_op = want_visible and 1 or 0
    local fade_sec = math.max(0.03, (opts.fade_duration or 160) / 1000)
    local op_changed = false

    if math.abs(state.ui_opacity - target_op) > 0.005 then
        local step = dt / fade_sec
        if target_op > state.ui_opacity then
            state.ui_opacity = math.min(1, state.ui_opacity + step)
        else
            state.ui_opacity = math.max(0, state.ui_opacity - step)
        end
        op_changed = true
    elseif state.ui_opacity ~= target_op then
        state.ui_opacity = target_op
        op_changed = true
    end

    local c1 = timeline.tick(state, dt)
    local c2 = controls.tick(state, dt)
    local c3 = menu.tick(state, dt)
    local c4 = panels.tick(state, dt)
    local anim_active = feedback.is_animating()

    render_frame()

    local stay_awake = want_visible or op_changed or c1 or c2 or c3 or c4
        or anim_active or menu.anim > 0.01 or panels.drawer_anim > 0.01
    if not stay_awake and tick_timer then
        tick_timer:kill()
    end
end

tick_timer = mp.add_periodic_timer(1 / 60, on_tick)

-- === Property Observers ===
local function sync_tracks(_, tracks)
    state.tracks = tracks or {}
    local sub_cnt = 0
    local sub_lbl = nil
    local aud_lbl = "Default"
    for _, tr in ipairs(state.tracks) do
        if tr.type == "sub" then
            sub_cnt = sub_cnt + 1
            if tr.selected then
                sub_lbl = utils.format_track_label(tr, "sub")
            end
        elseif tr.type == "audio" and tr.selected then
            aud_lbl = utils.format_track_label(tr, "audio")
        end
    end
    state.sub_count = sub_cnt
    state.active_sub_label = sub_lbl
    state.active_audio_label = aud_lbl
    wake_ui()
end

mp.observe_property("osd-dimensions", "native", function()
    update_scale()
    wake_ui()
end)
mp.observe_property("display-hidpi-scale", "number", function(_, v)
    state.hidpi_scale = v or 1.0
    update_scale()
    wake_ui()
end)
mp.observe_property("time-pos", "number", function(_, v)
    state.time_pos = v or 0
    if state.ui_opacity > 0.01 or panels.stats_open or panels.drawer_open then
        wake_ui()
    end
end)
mp.observe_property("duration", "number", function(_, v)
    state.duration = v or 0
    if v and v > 0 then
        playlist_mgr.record_duration(mp.get_property("path"), v)
    end
    wake_ui()
end)
mp.observe_property("pause", "bool", function(_, v)
    state.paused = v and true or false
    wake_ui()
end)
mp.observe_property("eof-reached", "bool", function(_, v)
    state.eof_reached = v and true or false
    wake_ui()
end)
mp.observe_property("volume", "number", function(_, v)
    state.volume = v or 100
    wake_ui()
end)
mp.observe_property("mute", "bool", function(_, v)
    state.muted = v and true or false
    wake_ui()
end)
mp.observe_property("speed", "number", function(_, v)
    state.speed = v or 1.0
    wake_ui()
end)
mp.observe_property("media-title", "string", function(_, v)
    state.title = v or ""
    wake_ui()
end)
mp.observe_property("fullscreen", "bool", function(_, v)
    state.fullscreen = v and true or false
    update_scale()
    bump_activity()
end)
mp.observe_property("idle-active", "bool", function(_, v)
    state.idle = v and true or false
    if state.idle then
        thumbs.hide()
    end
    wake_ui()
end)
mp.observe_property("track-list", "native", sync_tracks)
mp.observe_property("sub-visibility", "bool", function(_, v)
    state.sub_visible = v and true or false
    wake_ui()
end)
mp.observe_property("sid", "native", function(_, v)
    state.sid = v
    wake_ui()
end)
mp.observe_property("aid", "native", function(_, v)
    state.aid = v
    wake_ui()
end)
mp.observe_property("chapter-list", "native", function(_, v)
    state.chapters = v or {}
    wake_ui()
end)
mp.observe_property("playlist", "native", function(_, v)
    state.playlist = v or {}
    state.playlist_count = #state.playlist
    wake_ui()
end)
mp.observe_property("demuxer-cache-state", "native", function(_, v)
    state.cache_ranges = v and v["seekable-ranges"] or nil
    if state.ui_opacity > 0.01 then wake_ui() end
end)
mp.observe_property("hwdec-current", "string", function(_, v)
    state.hwdec_current = v or "no"
    wake_ui()
end)
mp.observe_property("video-params/h", "number", function(_, h)
    h = h or 0
    state.is_hd = h >= 720
    state.is_4k = h >= 2160
    wake_ui()
end)

-- === Continuous Mouse Position Observer (reliable on Wayland during drags) ===
local function handle_cursor_move(x, y, hover)
    if hover == false then
        state.mouse_in_window = false
        if timeline.dragging then timeline.on_mouse_up(state) end
        if controls.vol_dragging then controls.on_mouse_up(state) end
        down_target = nil
        thumbs.hide()
        update_mouse_binding_mode()
        wake_ui()
        return
    end
    if not x or not y then return end
    state.mouse_x = x
    state.mouse_y = y
    state.mouse_in_window = true
    if timeline.dragging then
        timeline.on_mouse_move(state)
    elseif controls.vol_dragging then
        controls.on_mouse_move(state)
    end
    sync_hover_flags()
    update_mouse_binding_mode()
    bump_activity()
end

mp.observe_property("mouse-pos", "native", function(_, pos)
    if type(pos) ~= "table" then return end
    handle_cursor_move(pos.x, pos.y, pos.hover)
end)

-- === Mouse Button & Wheel Event Handlers ===
local function on_left_down()
    refresh_mouse()
    state.mouse_in_window = true
    update_scale()
    controls.update_layout(state)
    timeline.update_layout(state, controls.bar_top_y)
    sync_hover_flags()
    bump_activity()

    -- 1. Popup panels / shortcuts modal (highest Z-order)
    if panels.any_modal_open() then
        panels.on_mouse_down(state)
        down_target = "panel"
        update_mouse_binding_mode()
        return
    end

    -- 2. Settings popover menu
    if menu.open then
        menu.on_mouse_down(state)
        down_target = "menu"
        update_mouse_binding_mode()
        return
    end

    -- 3. Interactive bottom/top controls (checked strictly BEFORE timeline)
    if state.ui_opacity >= 0.08 and not state.idle then
        if controls.on_mouse_down(state) then
            down_target = "controls"
            update_mouse_binding_mode()
            return
        end
        -- 4. Timeline (strictly bounded to timeline.hitbox)
        if timeline.on_mouse_down(state) then
            down_target = "timeline"
            update_mouse_binding_mode()
            return
        end
    end

    -- 5. Empty video canvas (click-to-play/pause; double-click fullscreen)
    if click_timer then
        cancel_pending_click()
        down_target = "canvas_dbl"
        return
    end
    down_target = "canvas"
end

local function on_left_up()
    refresh_mouse()
    local target = down_target
    down_target = nil

    if target == "timeline" or timeline.dragging then
        timeline.on_mouse_up(state)
        update_mouse_binding_mode()
        bump_activity()
        return
    end

    if target == "controls" or controls.vol_dragging or controls.pressed_btn_id then
        controls.on_mouse_up(state)
        update_mouse_binding_mode()
        bump_activity()
        return
    end

    if target == "canvas" and not state.idle then
        local delay = math.max(0.05, (opts.dblclick_delay or 200) / 1000)
        click_timer = mp.add_timeout(delay, function()
            click_timer = nil
            mp.commandv("cycle", "pause")
            feedback.trigger_playpause(not state.paused)
            bump_activity()
        end)
    end
    update_mouse_binding_mode()
end

local function on_right_down()
    refresh_mouse()
    state.mouse_in_window = true
    bump_activity()
    if panels.any_modal_open() then
        panels.close_modals()
        return
    end
    if controls.on_right_click(state) then return end
    if menu.open then
        menu.close()
    else
        state.toggle_menu()
    end
end

local function handle_wheel(delta)
    refresh_mouse()
    state.mouse_in_window = true
    sync_hover_flags()
    bump_activity()
    if panels.on_wheel(state, delta) then return end
    if menu.on_wheel(state, delta) then return end
    if timeline.is_hovered(state) then
        timeline.on_wheel(state, delta)
        return
    end
    if controls.on_wheel(state, delta) then return end

    if opts.wheel_action == "volume" then
        mp.commandv("add", "volume", delta * (opts.wheel_volume_step or 5))
        state.trigger_volume_feedback()
    elseif opts.wheel_action == "seek" then
        local step = delta * (opts.wheel_seek_step or 5)
        mp.commandv("seek", step)
        feedback.trigger_seek(step)
    end
end

-- Register bindings with set_key_bindings when supported (prevents VO drag interference on UI)
if mp.set_key_bindings and mp.enable_key_bindings then
    mp.set_key_bindings({
        {"MBTN_LEFT", on_left_up, on_left_down},
    }, "yt_mbtn_left", "force")
    mp.enable_key_bindings("yt_mbtn_left", "allow-vo-dragging+allow-hide-cursor")

    mp.set_key_bindings({
        {"MBTN_LEFT_DBL", on_left_dbl},
    }, "yt_mbtn_left_dbl", "force")
    mp.enable_key_bindings("yt_mbtn_left_dbl", "allow-vo-dragging+allow-hide-cursor")

    mp.set_key_bindings({
        {"MBTN_RIGHT", function() end, on_right_down},
    }, "yt_mbtn_right", "force")
    mp.enable_key_bindings("yt_mbtn_right", "allow-hide-cursor")

    mp.set_key_bindings({
        {"WHEEL_UP", function() handle_wheel(1) end},
        {"WHEEL_DOWN", function() handle_wheel(-1) end},
        {"Ctrl+WHEEL_UP", function()
            local step = opts.wheel_seek_step or 5
            mp.commandv("seek", step)
            feedback.trigger_seek(step)
            bump_activity()
        end},
        {"Ctrl+WHEEL_DOWN", function()
            local step = -(opts.wheel_seek_step or 5)
            mp.commandv("seek", step)
            feedback.trigger_seek(step)
            bump_activity()
        end},
    }, "yt_wheel", "force")
    mp.enable_key_bindings("yt_wheel", "allow-hide-cursor")
else
    mp.add_forced_key_binding("MBTN_LEFT", "yt_mbtn_left", function(info)
        if info.event == "down" then on_left_down()
        elseif info.event == "up" then on_left_up() end
    end, {complex = true})
    mp.add_forced_key_binding("MBTN_LEFT_DBL", "yt_mbtn_left_dbl", on_left_dbl)
    mp.add_forced_key_binding("MBTN_RIGHT", "yt_mbtn_right", function(info)
        if info.event == "down" then on_right_down() end
    end, {complex = true})
    mp.add_forced_key_binding("WHEEL_UP", "yt_wheel_up", function() handle_wheel(1) end)
    mp.add_forced_key_binding("WHEEL_DOWN", "yt_wheel_down", function() handle_wheel(-1) end)
end

-- Fallback MOUSE_MOVE / MOUSE_LEAVE for environments where mouse-pos isn't emitted
mp.add_forced_key_binding("MOUSE_MOVE", "yt_mouse_move", function()
    local mx, my = mp.get_mouse_pos()
    if mx and my then
        handle_cursor_move(mx, my, true)
    end
end)
mp.add_forced_key_binding("MOUSE_LEAVE", "yt_mouse_leave", function()
    handle_cursor_move(nil, nil, false)
end)

-- === Public Script Messages (bound from input.conf) ===
thumbs.register_messages()

mp.register_script_message("toggle-settings", function() state.toggle_menu() end)
mp.register_script_message("toggle-playlist", function() state.toggle_panel("playlist") end)
mp.register_script_message("toggle-chapters", function() state.toggle_panel("chapters") end)
mp.register_script_message("toggle-stats", function() state.toggle_stats() end)
mp.register_script_message("toggle-shortcuts", function() state.toggle_shortcuts() end)
mp.register_script_message("toggle-pip", function() state.toggle_pip() end)
mp.register_script_message("playlist-next-smart", function() playlist_mgr.next_video(state) end)
mp.register_script_message("playlist-prev-smart", function() playlist_mgr.prev_video(state) end)
mp.register_script_message("take-screenshot", function(mode) screenshot.capture(state, mode or "subtitles") end)
mp.register_script_message("open-file", function()
    dialogs.pick_video_files(true, playlist_mgr.get_current_dir(), state, function(paths)
        if paths then playlist_mgr.load_files(paths, false, state) end
    end)
end)
mp.register_script_message("open-folder", function()
    dialogs.pick_folder({title = "Open Video Folder", initial_dir = playlist_mgr.get_current_dir()}, state, function(dir)
        if dir then playlist_mgr.load_folder(dir, false, state) end
    end)
end)
mp.register_script_message("load-external-audio", function()
    dialogs.pick_audio_file(playlist_mgr.get_current_dir(), state, function(path)
        if not path then return end
        mp.commandv("audio-add", path, "select")
        local base = path:match("([^/]+)$") or path
        feedback.trigger_toast("Audio loaded: " .. base, "audio")
        wake_ui()
    end)
end)
mp.register_script_message("load-external-subtitle", function()
    dialogs.pick_subtitle_file(playlist_mgr.get_current_dir(), state, function(path)
        if not path then return end
        mp.commandv("sub-add", path, "select")
        mp.set_property_bool("sub-visibility", true)
        local base = path:match("([^/]+)$") or path
        feedback.trigger_toast("Subtitle loaded: " .. base, "subtitles")
        wake_ui()
    end)
end)

mp.register_script_message("flash-playpause", function()
    feedback.trigger_playpause(not state.paused)
    wake_ui()
end)
mp.register_script_message("flash-seek", function(delta)
    local d = tonumber(delta) or 0
    if d ~= 0 then feedback.trigger_seek(d) end
    wake_ui()
end)
mp.register_script_message("flash-volume", function()
    state.trigger_volume_feedback()
end)
mp.register_script_message("flash-speed", function()
    mp.add_timeout(0.02, function()
        local spd = mp.get_property_number("speed", 1.0)
        feedback.trigger_toast(string.format("%.2gx", spd):gsub("%.00x", "x"):gsub("(%.[1-9])0x", "%1x"), "speed")
        wake_ui()
    end)
end)
mp.register_script_message("flash-sub", function()
    mp.add_timeout(0.02, function() state.trigger_sub_feedback() end)
end)
mp.register_script_message("flash-sub-delay", function()
    mp.add_timeout(0.02, function()
        local d = mp.get_property_number("sub-delay", 0)
        feedback.trigger_toast(string.format("Sub delay: %+.1fs", d), "subtitles")
        wake_ui()
    end)
end)
mp.register_script_message("flash-audio-delay", function()
    mp.add_timeout(0.02, function()
        local d = mp.get_property_number("audio-delay", 0)
        feedback.trigger_toast(string.format("Audio delay: %+.1fs", d), "audio")
        wake_ui()
    end)
end)
mp.register_script_message("flash-pill", function(text)
    if text and text ~= "" then
        feedback.trigger_toast(text)
        wake_ui()
    end
end)

-- === Lifecycle Events ===
mp.register_event("file-loaded", function()
    state.idle = mp.get_property_bool("idle-active", false)
    playlist_mgr.autoload_folder(state)
    thumbs.on_file_change()
    bump_activity()
end)
mp.register_event("end-file", function()
    thumbs.on_file_change()
    timeline.dragging = false
    timeline.drag_time = nil
    controls.vol_dragging = false
    controls.pressed_btn_id = nil
    down_target = nil
end)
mp.register_event("shutdown", function()
    thumbs.cleanup_all()
end)
