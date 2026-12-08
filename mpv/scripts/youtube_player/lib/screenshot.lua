-- lib/screenshot.lua
-- Captures the current video frame via MPV's native screenshot-to-file API,
-- saving directly to /home/stitch/Pictures/Screenshots with collision-free naming.

local mp_utils = require "mp.utils"
local msg = require "mp.msg"

local M = {
    default_dir = "/home/stitch/Pictures/Screenshots",
}

local function sanitize_name(name)
    if not name or name == "" then return "mpv_video" end
    -- Strip extension if present
    name = name:gsub("%.[^%.]+$", "")
    name = name:gsub("[%c/\\:*?\"<>|]", "_")
    name = name:gsub("%s+", "_")
    name = name:gsub("_+", "_")
    name = name:gsub("^_+", ""):gsub("_+$", "")
    if #name > 64 then name = name:sub(1, 64) end
    if name == "" then return "mpv_video" end
    return name
end

local function format_stamp(sec)
    if not sec or sec < 0 or sec ~= sec then sec = 0 end
    local total = math.floor(sec + 0.5)
    local h = math.floor(total / 3600)
    local m = math.floor((total % 3600) / 60)
    local s = total % 60
    if h > 0 then
        return string.format("%02dh%02dm%02ds", h, m, s)
    end
    return string.format("%02dm%02ds", m, s)
end

local function ensure_dir(dir)
    local info = mp_utils.file_info(dir)
    if info and info.is_dir then
        return true, nil
    elseif info and not info.is_dir then
        return false, "Path exists and is not a directory"
    end

    local res = mp.command_native({
        name = "subprocess",
        playback_only = false,
        capture_stderr = true,
        args = {"mkdir", "-p", dir},
    })
    local after = mp_utils.file_info(dir)
    if res and res.status == 0 and after and after.is_dir then
        return true, nil
    end
    local reason = (res and res.stderr and res.stderr ~= "") and res.stderr:gsub("[\r\n]+$", "") or "permission denied or invalid path"
    return false, reason
end

local function unique_filepath(dir, base, ext)
    local candidate = string.format("%s/%s.%s", dir, base, ext)
    if not mp_utils.file_info(candidate) then
        return candidate, string.format("%s.%s", base, ext)
    end
    for i = 2, 9999 do
        local name = string.format("%s_%d.%s", base, i, ext)
        candidate = string.format("%s/%s", dir, name)
        if not mp_utils.file_info(candidate) then
            return candidate, name
        end
    end
    return nil, nil
end

function M.capture(state, mode)
    mode = mode or "subtitles"
    local dir = (state and state.opts and state.opts.screenshot_dir and state.opts.screenshot_dir ~= "")
        and state.opts.screenshot_dir or M.default_dir
    dir = dir:gsub("/+$", "")

    local ok, err = ensure_dir(dir)
    if not ok then
        local emsg = "Screenshot failed: " .. dir .. " (" .. tostring(err) .. ")"
        msg.error(emsg)
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("Screenshot error: cannot access folder")
        end
        return false
    end

    local has_vid = mp.get_property_number("vid", 0)
    if not has_vid or has_vid == 0 then
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("No active video frame")
        end
        return false
    end

    local raw_title = mp.get_property("media-title") or mp.get_property("filename") or "mpv_video"
    local stem = sanitize_name(raw_title)
    local stamp = format_stamp(mp.get_property_number("time-pos", 0))
    local ext = mp.get_property("screenshot-format", "png")
    if ext == "" then ext = "png" end

    local base = string.format("%s_%s", stem, stamp)
    local full_path, short_name = unique_filepath(dir, base, ext)
    if not full_path then
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("Screenshot error: too many files")
        end
        return false
    end

    local res, cmd_err = mp.command_native({"screenshot-to-file", full_path, mode})
    local created = mp_utils.file_info(full_path)
    if not cmd_err and (res == nil or res == true or (type(res) == "table" and not res.error)) and created and created.size and created.size > 0 then
        msg.info("Screenshot saved: " .. full_path)
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("Saved: " .. short_name, "screenshot")
        end
        return true
    end

    msg.error("screenshot-to-file failed for: " .. full_path)
    if state and state.trigger_pill_toast then
        state.trigger_pill_toast("Screenshot failed (check permissions)")
    end
    return false
end

return M
