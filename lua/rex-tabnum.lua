-- Start from a rexpack events callback, never from the configuration VM.
local M = {}

local spinner_frames = {
    ["⠋"] = true, ["⠙"] = true, ["⠹"] = true, ["⠸"] = true, ["⠼"] = true,
    ["⠴"] = true, ["⠦"] = true, ["⠧"] = true, ["⠇"] = true, ["⠏"] = true,
}

local function strip_spinner(title)
    -- Codex prepends a three-byte Braille frame and a space while working.
    local frame, body = title:match("^(...) (.+)$")
    if spinner_frames[frame] then return body end
    return title
end

local function disappeared(err)
    local message = tostring(err)
    return message:find("code=session_not_found", 1, true)
        or message:find("code=window_not_found", 1, true)
end

-- Use a byte limit as well as preserving UTF-8 boundaries (also safe on Lua 5.1).
local function truncate(text, limit)
    if #text <= limit then return text end
    local stop = limit + 1
    while stop > 1 do
        local byte = text:byte(stop)
        if byte < 128 or byte >= 192 then break end
        stop = stop - 1
    end
    return text:sub(1, stop - 1)
end

local function terminal_title(api, target)
    local terminal = api.block.call("com.superlogical.terminal", "title", target)
    if not terminal then return end

    local process = api.block.call("com.superlogical.terminal", "process", target)
    local foreground = process and process.foreground
    local owner = terminal.owner
    -- OSC titles survive process exit. Discard a title owned by a different process.
    if foreground and owner and (owner.pid ~= foreground.pid or owner.name ~= foreground.name) then
        return foreground.name
    end
    if terminal.title and terminal.title ~= "" then return terminal.title end
    return foreground and foreground.name
end

function M.start(api, options)
    if options == nil then options = {} end
    assert(type(options) == "table", "rex-tabnum: options must be a table")
    local scope = options.tab_scope
    assert(scope == nil or scope == "session" or scope == "global",
        "rex-tabnum: tab_scope must be 'session' or 'global'")
    local global = scope == "global"
    local attached, pending, offsets = {}, {}, {}
    local function sync_session(session_id, offset)
        if not session_id then return end
        if not attached[session_id] then
            local result, err = api.session.attach{ session_id = session_id }
            if not result then
                if disappeared(err) then return end
                error("tab numbering: " .. tostring(err))
            end
            attached[session_id] = true
        end
        local view, err = api.session.view{ session_id = session_id }
        if not view then
            if disappeared(err) then
                attached[session_id] = nil
                return
            end
            error("tab numbering: " .. tostring(err))
        end
        local windows = view.windows or {}
        for index, window in ipairs(windows) do
            -- A leading '<digits>. ' is reserved for the managed index.
            local title = (window.label or ""):gsub("^%d+%. ", "", 1)
            if window.focused_block_id then
                title = terminal_title(api, {
                    session_id = session_id,
                    block_id = window.focused_block_id,
                }) or title
            end
            local prefix = tostring(offset + index - 1) .. ". "
            local label = prefix .. truncate(strip_spinner(title), 128 - #prefix)
            -- Renaming emits more view/label events. No-op writes must be skipped.
            if label ~= window.label then
                local result, write_err = api.session.set_window_label{
                    session_id = session_id,
                    window_id = window.window_id,
                    label = label,
                }
                if not result and not disappeared(write_err) then
                    error("tab numbering: " .. tostring(write_err))
                end
            end
        end
        return #windows
    end

    local function sync_all()
        local sessions, err = api.call("session.list")
        if not sessions then error("tab numbering: " .. tostring(err)) end
        local offset = 0
        for _, session in ipairs(sessions.sessions or {}) do
            local id = session.session_id
            local count = sync_session(id, offset)
            if global and count then
                offsets[id] = offset
                offset = offset + count
            end
        end
    end

    local function sync(session_id)
        if global and not offsets[session_id] then return sync_all() end
        sync_session(session_id, offsets[session_id] or 0)
    end

    -- Structural events can shift every later session. One full pass also
    -- covers any pending title or focus updates.
    local all_timer
    local function schedule_all()
        if all_timer then return end
        for _, timer in pairs(pending) do timer:cancel() end
        pending = {}
        all_timer = api.after(0.1, function()
            all_timer = nil
            sync_all()
        end)
    end
    local function schedule(session_id)
        if not session_id or pending[session_id] or all_timer then return end
        pending[session_id] = api.after(0.1, function()
            pending[session_id] = nil
            sync(session_id)
        end)
    end
    local function changed(ctx) schedule(ctx.session_id) end
    api.on("terminal.title_changed", changed)
    api.on("terminal.process_changed", changed)
    api.on("window_created", global and schedule_all or changed)
    api.on("window_closed", global and schedule_all or changed)
    api.on("window_label_changed", changed)
    -- Covers focus changes and drag/reorder as well as structural changes.
    api.on("session_view_changed", changed)
    if global then api.on("session_moved", schedule_all) end
    api.on("session_created", global and schedule_all or function(_, event)
        if event.session then schedule(event.session.session_id) end
    end)
    api.on("session_destroyed", function(_, event)
        local session_id = event.session_id
        attached[session_id] = nil
        offsets[session_id] = nil
        if global then return schedule_all() end
        if pending[session_id] then
            pending[session_id]:cancel()
            pending[session_id] = nil
        end
    end)

    sync_all()
    return global and sync_all or sync
end

return M
