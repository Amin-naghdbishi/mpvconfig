-- lib/thumbs.lua
-- Integrates with thumbfast.lua to display responsive timeline thumbnail previews,
-- applies optional LuaJIT FFI anti-aliased rounded corners on BGRA frames,
-- and maintains an in-session tmpfs LRU cache to minimize CPU/GPU usage.

local mp_utils = require "mp.utils"
local msg = require "mp.msg"
local utils = require "lib/utils"

local M = {}

local has_ffi, ffi = pcall(require, "ffi")

local pid = mp_utils.getpid and mp_utils.getpid() or math.random(10000, 99999)
local cache_dir = "/tmp/mpv-yt-thumbs-" .. tostring(pid)

local state = {
    info = {
        width = 0,
        height = 0,
        scale_factor = 1,
        disabled = true,
        available = false,
        overlay_id = 42,
    },
    visible = false,
    last_x = nil,
    last_y = nil,
    last_bucket = nil,
    last_req_time = nil,
    pending_bucket = nil,
    pending_x = nil,
    pending_y = nil,
    current_path = nil,
    cache_order = {},     -- LRU keys oldest..newest
    cache_map = {},       -- key -> { path, w, h, scale_factor }
    max_cache = 64,
    rounded = true,
    radius = 10,
    slot_counter = 0,
    dir_ready = false,
}

local function ensure_cache_dir()
    if state.dir_ready then return true end
    local info = mp_utils.file_info(cache_dir)
    if info and info.is_dir then
        state.dir_ready = true
        return true
    end
    local res = mp.command_native({
        name = "subprocess",
        playback_only = false,
        args = {"mkdir", "-p", cache_dir},
    })
    if res and res.status == 0 then
        state.dir_ready = true
        return true
    end
    return false
end

local function clear_cache_files()
    for _, entry in pairs(state.cache_map) do
        if entry.path then os.remove(entry.path) end
    end
    state.cache_map = {}
    state.cache_order = {}
    state.current_path = nil
end

function M.cleanup_all()
    M.hide()
    clear_cache_files()
    if state.dir_ready then
        mp.command_native({
            name = "subprocess",
            playback_only = false,
            args = {"rm", "-rf", cache_dir},
        })
        state.dir_ready = false
    end
end

function M.configure(opts)
    if not opts then return end
    if opts.thumb_cache_size ~= nil then
        state.max_cache = math.max(0, math.floor(opts.thumb_cache_size))
    end
    if opts.thumb_rounded ~= nil then
        state.rounded = opts.thumb_rounded and true or false
    end
    if opts.thumb_radius ~= nil then
        state.radius = math.max(0, opts.thumb_radius)
    end
end

function M.get_dimensions()
    return state.info.width or 0, state.info.height or 0
end

function M.is_available()
    return state.info.available and not state.info.disabled
        and (state.info.width or 0) > 0 and (state.info.height or 0) > 0
end

-- Apply smooth anti-aliased rounded corners to raw BGRA buffer in-place via LuaJIT FFI.
-- MPV overlay-add expects premultiplied alpha in BGRA format.
local function round_bgra_corners(bytes, w, h, radius)
    if not has_ffi or not state.rounded or radius <= 0 then
        return bytes
    end
    local expected = w * h * 4
    if #bytes < expected then return bytes end

    local r = math.min(radius, math.floor(w / 2), math.floor(h / 2))
    if r < 2 then return bytes end

    local buf = ffi.new("uint8_t[?]", expected)
    ffi.copy(buf, bytes, expected)

    local stride = w * 4
    local r_outer = r + 0.5
    local r_inner = r - 0.5

    local function process_corner(cx, cy, x_start, x_end, y_start, y_end)
        for py = y_start, y_end do
            local dy = (py + 0.5) - cy
            local dy2 = dy * dy
            local row_off = py * stride
            for px = x_start, x_end do
                local dx = (px + 0.5) - cx
                local dist = math.sqrt(dx * dx + dy2)
                if dist >= r_outer then
                    local idx = row_off + px * 4
                    buf[idx] = 0
                    buf[idx + 1] = 0
                    buf[idx + 2] = 0
                    buf[idx + 3] = 0
                elseif dist > r_inner then
                    local alpha = r_outer - dist
                    if alpha < 0 then alpha = 0 elseif alpha > 1 then alpha = 1 end
                    local idx = row_off + px * 4
                    buf[idx] = math.floor(buf[idx] * alpha + 0.5)
                    buf[idx + 1] = math.floor(buf[idx + 1] * alpha + 0.5)
                    buf[idx + 2] = math.floor(buf[idx + 2] * alpha + 0.5)
                    buf[idx + 3] = math.floor(255 * alpha + 0.5)
                end
            end
        end
    end

    -- Top-left, Top-right, Bottom-left, Bottom-right corners only (fast O(r^2))
    process_corner(r, r, 0, r - 1, 0, r - 1)
    process_corner(w - r, r, w - r, w - 1, 0, r - 1)
    process_corner(r, h - r, 0, r - 1, h - r, h - 1)
    process_corner(w - r, h - r, w - r, w - 1, h - r, h - 1)

    return ffi.string(buf, expected)
end

local function overlay_show(path, x, y, w, h, scale_factor, overlay_id)
    local sw = (scale_factor and scale_factor ~= 1) and (w * scale_factor) or nil
    local sh = (scale_factor and scale_factor ~= 1) and (h * scale_factor) or nil
    mp.command_native_async({
        "overlay-add", overlay_id, math.floor(x + 0.5), math.floor(y + 0.5),
        path, 0, "bgra", w, h, 4 * w, sw, sh
    }, function() end)
    state.visible = true
    state.current_path = path
    state.last_x = x
    state.last_y = y
end

local function touch_lru(key)
    for i = #state.cache_order, 1, -1 do
        if state.cache_order[i] == key then
            table.remove(state.cache_order, i)
            break
        end
    end
    table.insert(state.cache_order, key)
end

local function store_cache(key, src_bgra_path, w, h, scale_factor)
    if state.max_cache <= 0 or not ensure_cache_dir() then
        return nil
    end

    local f = io.open(src_bgra_path, "rb")
    if not f then return nil end
    local bytes = f:read("*a")
    f:close()
    if not bytes or #bytes < w * h * 4 then return nil end

    local processed = round_bgra_corners(bytes, w, h, state.radius)

    state.slot_counter = state.slot_counter + 1
    local tmp_out = string.format("%s/slot_%d.tmp", cache_dir, state.slot_counter)
    local final_out = string.format("%s/slot_%d.bgra", cache_dir, state.slot_counter)

    local wf = io.open(tmp_out, "wb")
    if not wf then return nil end
    wf:write(processed)
    wf:close()
    os.rename(tmp_out, final_out)

    -- Evict oldest if full (skip deleting if currently displayed; remove on next hide/evict)
    while #state.cache_order >= state.max_cache do
        local oldest_key = table.remove(state.cache_order, 1)
        local oldest = state.cache_map[oldest_key]
        state.cache_map[oldest_key] = nil
        if oldest and oldest.path and oldest.path ~= state.current_path then
            os.remove(oldest.path)
        end
    end

    local entry = {path = final_out, w = w, h = h, scale_factor = scale_factor}
    state.cache_map[key] = entry
    touch_lru(key)
    return entry
end

local function bucket_time(sec, duration)
    if not duration or duration <= 0 then
        return utils.round(sec)
    end
    -- ~240 buckets across video, minimum 0.5s granularity
    local step = math.max(0.5, math.min(2.0, duration / 240))
    return math.floor(sec / step + 0.5) * step
end

function M.request(sec, duration, x, y, script_name)
    if not M.is_available() then return end

    local b_sec = bucket_time(sec, duration)
    local key = string.format("%.2f", b_sec)
    local cached = state.cache_map[key]

    if cached then
        touch_lru(key)
        if not state.visible or state.current_path ~= cached.path or state.last_x ~= x or state.last_y ~= y then
            overlay_show(cached.path, x, y, cached.w, cached.h, cached.scale_factor, state.info.overlay_id or 42)
        end
        return
    end

    -- Keep existing cached/previous frame positioned smoothly while thumbfast decodes
    state.pending_bucket = key
    state.pending_x = x
    state.pending_y = y

    if state.visible and state.current_path and (state.last_x ~= x or state.last_y ~= y) then
        local w = math.floor((state.info.width or 0) / (state.info.scale_factor or 1))
        local h = math.floor((state.info.height or 0) / (state.info.scale_factor or 1))
        if w > 0 and h > 0 then
            overlay_show(state.current_path, x, y, w, h, state.info.scale_factor, state.info.overlay_id or 42)
        end
    end

    if has_ffi or state.max_cache > 0 then
        mp.commandv("script-message-to", "thumbfast", "thumb", sec, "", "", script_name)
    else
        mp.commandv("script-message-to", "thumbfast", "thumb", sec, x, y)
        state.visible = true
    end
end

function M.hide()
    if state.visible then
        local oid = state.info.overlay_id or 42
        mp.command_native_async({"overlay-remove", oid}, function() end)
        mp.commandv("script-message-to", "thumbfast", "clear")
        state.visible = false
        state.last_x = nil
        state.last_y = nil
        state.pending_bucket = nil
    end
end

function M.on_file_change()
    M.hide()
    clear_cache_files()
end

function M.register_messages()
    mp.register_script_message("thumbfast-info", function(json)
        local data = mp_utils.parse_json(json)
        if type(data) ~= "table" or not data.width or not data.height then
            msg.warn("thumbfast-info: invalid payload")
            return
        end
        state.info = data
    end)

    mp.register_script_message("thumbfast-render", function(json)
        local data = mp_utils.parse_json(json)
        if type(data) ~= "table" or not data.width or not data.height or not data.thumbnail then
            return
        end
        if not state.pending_x or not state.pending_y then
            return
        end
        local src = data.thumbnail .. ".bgra"
        local key = state.pending_bucket or "live"
        local entry = store_cache(key, src, data.width, data.height, data.scale_factor or 1)
        if entry then
            overlay_show(
                entry.path,
                state.pending_x,
                state.pending_y,
                entry.w,
                entry.h,
                entry.scale_factor,
                data.overlay_id or state.info.overlay_id or 42
            )
        else
            -- Direct fallback if cache dir unavailable
            overlay_show(
                src,
                state.pending_x,
                state.pending_y,
                data.width,
                data.height,
                data.scale_factor or 1,
                data.overlay_id or state.info.overlay_id or 42
            )
        end
    end)
end

return M
