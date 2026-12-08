-- lib/playlist_mgr.lua
-- Folder auto-discovery, natural filename sorting (Video 1 < Video 2 < Video 10),
-- smart Previous/Next navigation, playlist manipulation, and session save/restore.

local mp_utils = require "mp.utils"
local utils = require "lib/utils"

local M = {
    VIDEO_EXTS = {
        ["3g2"] = true, ["3gp"] = true, ["avi"] = true, ["divx"] = true,
        ["f4v"] = true, ["flv"] = true, ["m2ts"] = true, ["m4v"] = true,
        ["mj2"] = true, ["mkv"] = true, ["mov"] = true, ["mp4"] = true,
        ["mpeg"] = true, ["mpg"] = true, ["mts"] = true, ["mxf"] = true,
        ["ogv"] = true, ["rm"] = true, ["rmvb"] = true, ["ts"] = true,
        ["vob"] = true, ["webm"] = true, ["wmv"] = true, ["y4m"] = true,
    },
    autoloaded_dir = nil,
    last_prev_tap = 0,
    shuffled = false,
    durations = {}, -- path -> duration in seconds cached during session
    session_file = "/tmp/mpv-yt-session-playlist.m3u8",
}

function M.is_video_filename(name)
    if not name or name == "" then return false end
    if name:sub(1, 1) == "." then return false end
    local ext = name:match("%.([^%.]+)$")
    if not ext then return false end
    return M.VIDEO_EXTS[ext:lower()] == true
end

function M.is_network_path(path)
    if not path or path == "" then return true end
    if path == "-" or path == "/dev/stdin" then return true end
    return path:match("^[%a][%w+.-]*://") ~= nil
end

-- Natural human alphanumeric comparator: "Video 2.mp4" < "Video 10.mp4"
function M.natural_key(str)
    local function padnum(n, d)
        if #d > 0 then
            return ("%03d%s%.12f"):format(#n, n, tonumber(d) / (10 ^ #d))
        end
        return ("%03d%s"):format(#n, n)
    end
    return tostring(str):lower():gsub("0*(%d+)%.?(%d*)", padnum)
end

function M.natural_sort(list)
    local tuples = {}
    for i, item in ipairs(list) do
        tuples[i] = {M.natural_key(item), item}
    end
    table.sort(tuples, function(a, b)
        if a[1] == b[1] then
            return #b[2] < #a[2]
        end
        return a[1] < b[1]
    end)
    for i, t in ipairs(tuples) do
        list[i] = t[2]
    end
    return list
end

local function join_path(dir, file)
    if mp_utils.join_path then
        return mp_utils.join_path(dir, file)
    end
    if dir == "" or dir == "." then return file end
    if dir:sub(-1) == "/" then return dir .. file end
    return dir .. "/" .. file
end

local function normalize_dir(dir)
    if not dir or dir == "" then return "." end
    if #dir > 1 and dir:sub(-1) == "/" then
        return dir:sub(1, -2)
    end
    return dir
end

function M.get_current_dir()
    local path = mp.get_property("path")
    if not path or M.is_network_path(path) then
        return os.getenv("HOME")
    end
    local dir = mp_utils.split_path(path)
    return normalize_dir(dir)
end

function M.scan_video_folder(dir)
    local raw = mp_utils.readdir(dir, "files") or {}
    local videos = {}
    for _, name in ipairs(raw) do
        if M.is_video_filename(name) then
            table.insert(videos, name)
        end
    end
    M.natural_sort(videos)
    local out = {}
    for _, name in ipairs(videos) do
        table.insert(out, join_path(dir, name))
    end
    return out
end

-- Auto-populate MPV's playlist with sibling videos in the same directory
function M.autoload_folder(state)
    if state and state.opts and state.opts.auto_load_folder == false then return end

    local path = mp.get_property("path")
    if not path or M.is_network_path(path) then return end

    local count = mp.get_property_number("playlist-count", 0)
    local dir, filename = mp_utils.split_path(path)
    if not dir or not filename or not M.is_video_filename(filename) then return end

    local norm_dir = normalize_dir(dir)
    -- Only autoload when user opened a single file (don't clobber explicit multi-file playlists)
    if count > 1 then
        M.autoloaded_dir = norm_dir
        return
    end
    if M.autoloaded_dir == norm_dir and count >= 1 then
        return
    end

    local files = M.scan_video_folder(norm_dir)
    if #files <= 1 then
        M.autoloaded_dir = norm_dir
        return
    end

    local cur_idx = nil
    for i, full in ipairs(files) do
        local _, base = mp_utils.split_path(full)
        if full == path or base == filename then
            cur_idx = i
            break
        end
    end
    if not cur_idx then return end

    -- Insert siblings before and after current file without interrupting playback
    local target_before = 0
    for i = 1, cur_idx - 1 do
        local old_cnt = mp.get_property_number("playlist-count", 1)
        mp.commandv("loadfile", files[i], "append")
        mp.commandv("playlist-move", old_cnt, target_before)
        target_before = target_before + 1
    end
    for i = cur_idx + 1, #files do
        mp.commandv("loadfile", files[i], "append")
    end

    M.autoloaded_dir = norm_dir
end

function M.record_duration(path, dur)
    if path and dur and dur > 0 then
        M.durations[path] = dur
    end
end

function M.get_duration(path)
    return path and M.durations[path] or nil
end

function M.next_video(state)
    local count = mp.get_property_number("playlist-count", 0)
    local pos = mp.get_property_number("playlist-pos", -1)
    local loop_pl = mp.get_property("loop-playlist", "no")

    if count <= 1 then
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("No next video", "pl_next")
        end
        return false
    end
    if pos >= count - 1 and loop_pl == "no" then
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("End of playlist", "pl_next")
        end
        return false
    end

    mp.commandv("playlist-next", "force")
    if state and state.trigger_pill_toast then
        state.trigger_pill_toast("Next video", "pl_next")
    end
    return true
end

-- Desktop-player smart Previous:
-- Restart current video if > threshold (5s) unless double-tapped within 1.5s.
function M.prev_video(state)
    local count = mp.get_property_number("playlist-count", 0)
    local pos = mp.get_property_number("playlist-pos", -1)
    local time_pos = mp.get_property_number("time-pos", 0)
    local loop_pl = mp.get_property("loop-playlist", "no")
    local threshold = (state and state.opts and state.opts.prev_restart_threshold) or 5
    local now = mp.get_time()

    if time_pos > threshold and (now - M.last_prev_tap) > 1.5 then
        M.last_prev_tap = now
        mp.commandv("seek", 0, "absolute")
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("Restarted (press again for previous)", "pl_prev")
        end
        return true
    end
    M.last_prev_tap = 0

    if count <= 1 or (pos <= 0 and loop_pl == "no") then
        mp.commandv("seek", 0, "absolute")
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast(count <= 1 and "Restarted video" or "Start of playlist", "pl_prev")
        end
        return false
    end

    mp.commandv("playlist-prev", "force")
    if state and state.trigger_pill_toast then
        state.trigger_pill_toast("Previous video", "pl_prev")
    end
    return true
end

function M.load_files(paths, append, state)
    if not paths or #paths == 0 then return end
    if append then
        for _, p in ipairs(paths) do
            mp.commandv("loadfile", p, "append-play")
        end
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast(string.format("Added %d file(s)", #paths), "playlist")
        end
    else
        M.autoloaded_dir = nil
        mp.commandv("loadfile", paths[1], "replace")
        for i = 2, #paths do
            mp.commandv("loadfile", paths[i], "append")
        end
        if #paths > 1 then
            local dir = mp_utils.split_path(paths[1])
            M.autoloaded_dir = normalize_dir(dir)
        end
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast(string.format("Playing %d file(s)", #paths), "playlist")
        end
    end
end

function M.load_folder(dir, append, state)
    if not dir or dir == "" then return end
    local files = M.scan_video_folder(dir)
    if #files == 0 then
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("No video files found in folder")
        end
        return
    end
    M.autoloaded_dir = normalize_dir(dir)
    if append then
        for _, p in ipairs(files) do
            mp.commandv("loadfile", p, "append-play")
        end
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast(string.format("Added %d video(s) from folder", #files), "folder")
        end
    else
        mp.commandv("loadfile", files[1], "replace")
        for i = 2, #files do
            mp.commandv("loadfile", files[i], "append")
        end
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast(string.format("Loaded folder (%d videos)", #files), "folder")
        end
    end
end

function M.remove_index(idx0)
    local count = mp.get_property_number("playlist-count", 0)
    if idx0 < 0 or idx0 >= count then return end
    mp.commandv("playlist-remove", idx0)
end

function M.move_index(from0, to0)
    local count = mp.get_property_number("playlist-count", 0)
    if from0 < 0 or from0 >= count or to0 < 0 or to0 >= count or from0 == to0 then return end
    -- mpv playlist-move shifts destination down when moving forward
    local dst = (to0 > from0) and (to0 + 1) or to0
    mp.commandv("playlist-move", from0, dst)
end

function M.clear_playlist(state)
    mp.commandv("playlist-clear")
    if state and state.trigger_pill_toast then
        state.trigger_pill_toast("Cleared queued items", "trash")
    end
end

function M.toggle_shuffle(state)
    if M.shuffled then
        mp.commandv("playlist-unshuffle")
        M.shuffled = false
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("Shuffle: Off", "shuffle")
        end
    else
        mp.commandv("playlist-shuffle")
        M.shuffled = true
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("Shuffle: On", "shuffle")
        end
    end
end

function M.save_session(state)
    local pl = mp.get_property_native("playlist") or {}
    if #pl == 0 then
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("Playlist is empty")
        end
        return false
    end
    local f, err = io.open(M.session_file, "w")
    if not f then
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("Could not save playlist: " .. tostring(err))
        end
        return false
    end
    f:write("#EXTM3U\n")
    for _, item in ipairs(pl) do
        if item.filename then
            f:write(item.filename .. "\n")
        end
    end
    f:close()
    if state and state.trigger_pill_toast then
        state.trigger_pill_toast(string.format("Saved %d item(s)", #pl), "save")
    end
    return true
end

function M.restore_session(state)
    local info = mp_utils.file_info(M.session_file)
    if not info then
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("No saved temporary playlist found")
        end
        return false
    end
    local paths = {}
    for line in io.lines(M.session_file) do
        local s = line:gsub("^%s+", ""):gsub("%s+$", "")
        if s ~= "" and s:sub(1, 1) ~= "#" then
            table.insert(paths, s)
        end
    end
    if #paths == 0 then
        if state and state.trigger_pill_toast then
            state.trigger_pill_toast("Saved playlist is empty")
        end
        return false
    end
    M.load_files(paths, false, state)
    return true
end

return M
