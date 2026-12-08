-- lib/dialogs.lua
-- Wayland-native file & folder pickers for Arch Linux (zenity primary, kdialog fallback).
-- Uses mp.command_native_async with pure argument arrays (zero shell injection).

local mp_utils = require "mp.utils"

local M = {}

local function trim(s)
    if not s then return "" end
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function split_lines(str)
    local out = {}
    if not str or str == "" then return out end
    for line in str:gmatch("[^\r\n]+") do
        local t = trim(line)
        if t ~= "" then
            table.insert(out, t)
        end
    end
    return out
end

local function detect_backend()
    for _, bin in ipairs({"zenity", "kdialog", "yad"}) do
        local res = mp.command_native({
            name = "subprocess",
            playback_only = false,
            capture_stdout = true,
            args = {"which", bin},
        })
        if res and res.status == 0 then
            return bin
        end
    end
    return nil
end

local function ensure_trailing_slash(dir)
    if not dir or dir == "" then return nil end
    if dir:sub(-1) ~= "/" then
        return dir .. "/"
    end
    return dir
end

local function run_dialog(args, multiple, cb)
    mp.command_native_async({
        name = "subprocess",
        playback_only = false,
        capture_stdout = true,
        args = args,
    }, function(success, result)
        if not success or not result or result.status ~= 0 then
            -- Status 1 is user cancellation; treat cleanly without error.
            if cb then cb(nil) end
            return
        end
        local lines = split_lines(result.stdout)
        if #lines == 0 then
            if cb then cb(nil) end
            return
        end
        if multiple then
            if cb then cb(lines) end
        else
            if cb then cb(lines[1]) end
        end
    end)
end

local function notify_missing(state)
    if state and state.trigger_pill_toast then
        state.trigger_pill_toast("Install 'zenity' for native file dialogs")
    end
end

function M.pick_files(opts, state, cb)
    opts = opts or {}
    local backend = detect_backend()
    if not backend then
        notify_missing(state)
        if cb then cb(nil) end
        return false
    end

    local title = opts.title or "Select File"
    local multiple = opts.multiple and true or false
    local start_dir = ensure_trailing_slash(opts.initial_dir)
    local args

    if backend == "zenity" or backend == "yad" then
        args = {backend, "--file-selection", "--title=" .. title}
        if multiple then
            table.insert(args, "--multiple")
            table.insert(args, "--separator=\n")
        end
        if start_dir then
            table.insert(args, "--filename=" .. start_dir)
        end
        if opts.filters then
            for _, f in ipairs(opts.filters) do
                table.insert(args, "--file-filter=" .. f)
            end
        end
    else
        args = {"kdialog", "--getopenfilename", start_dir or ".", opts.kdialog_filter or "*"}
        if multiple then
            table.insert(args, "--multiple")
            table.insert(args, "--separate-output")
        end
        table.insert(args, "--title")
        table.insert(args, title)
    end

    run_dialog(args, multiple, cb)
    return true
end

function M.pick_folder(opts, state, cb)
    opts = opts or {}
    local backend = detect_backend()
    if not backend then
        notify_missing(state)
        if cb then cb(nil) end
        return false
    end

    local title = opts.title or "Select Folder"
    local start_dir = ensure_trailing_slash(opts.initial_dir)
    local args

    if backend == "zenity" or backend == "yad" then
        args = {backend, "--file-selection", "--directory", "--title=" .. title}
        if start_dir then
            table.insert(args, "--filename=" .. start_dir)
        end
    else
        args = {"kdialog", "--getexistingdirectory", start_dir or ".", "--title", title}
    end

    run_dialog(args, false, cb)
    return true
end

function M.pick_video_files(multiple, initial_dir, state, cb)
    return M.pick_files({
        title = multiple and "Add Videos to Playlist" or "Open Video File",
        multiple = multiple,
        initial_dir = initial_dir,
        filters = {
            "Video files | *.mp4 *.mkv *.webm *.mov *.avi *.m4v *.flv *.ts *.m2ts *.mts *.mpg *.mpeg *.wmv *.ogv *.3gp *.3g2 *.vob *.rmvb",
            "All files | *",
        },
        kdialog_filter = "*.mp4 *.mkv *.webm *.mov *.avi *.m4v *.flv *.ts *.m2ts *.mpg *.mpeg *.wmv *.ogv|Video files",
    }, state, cb)
end

function M.pick_audio_file(initial_dir, state, cb)
    return M.pick_files({
        title = "Load External Audio File",
        multiple = false,
        initial_dir = initial_dir,
        filters = {
            "Audio files | *.mp3 *.flac *.wav *.aac *.m4a *.ogg *.opus *.mka *.wma *.aiff *.ape *.ac3 *.dts *.eac3",
            "All files | *",
        },
        kdialog_filter = "*.mp3 *.flac *.wav *.aac *.m4a *.ogg *.opus *.mka *.wma|Audio files",
    }, state, cb)
end

function M.pick_subtitle_file(initial_dir, state, cb)
    return M.pick_files({
        title = "Load External Subtitle File",
        multiple = false,
        initial_dir = initial_dir,
        filters = {
            "Subtitle files | *.srt *.ass *.ssa *.vtt *.sub *.idx *.sup *.smi *.lrc *.txt",
            "All files | *",
        },
        kdialog_filter = "*.srt *.ass *.ssa *.vtt *.sub *.idx *.sup|Subtitle files",
    }, state, cb)
end

return M
