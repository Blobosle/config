local M = {}
local api = vim.api
local store_path = vim.fn.stdpath("data") .. "/user-build-commands.json"
local errors = api.nvim_create_namespace("user.build")
local headers = api.nvim_create_namespace("user.build.headers")
local header_pattern = "^%[(/.*)%]$"
local views = {}

local function current_dir()
    local dir
    if vim.bo.buftype == "terminal" and _G.terminal_cwd then
        dir = _G.terminal_cwd(api.nvim_get_current_buf())
    elseif vim.bo.filetype == "netrw" then
        dir = vim.b.netrw_curdir or vim.g.netrw_curdir
    else
        local path = api.nvim_buf_get_name(0)
        if path ~= "" and not path:match("^%w+://") then
            dir = vim.fn.isdirectory(path) == 1 and path or vim.fs.dirname(path)
        end
    end
    dir = dir or vim.fn.getcwd()
    return vim.uv.fs_realpath(dir) or dir
end

local function contains(root, dir)
    return root == "/" or dir == root or vim.startswith(dir, root .. "/")
end

local function read_store()
    local stat, _, code = vim.uv.fs_stat(store_path)
    if not stat and code == "ENOENT" then
        return { projects = vim.empty_dict() }
    end
    local store = vim.json.decode(table.concat(vim.fn.readfile(store_path), "\n"))
    assert(type(store) == "table" and type(store.projects) == "table", "Invalid build command store")
    for root, project in pairs(store.projects) do
        assert(type(root) == "string" and type(project) == "table" and vim.islist(project.commands),
            "Invalid build project in " .. store_path)
    end
    return store
end

local function write_store(store)
    if not next(store.projects) then
        store.projects = vim.empty_dict()
    end
    local json = vim.json.encode(store)
    vim.fn.mkdir(vim.fs.dirname(store_path), "p")
    local fd, temp = vim.uv.fs_mkstemp(store_path .. ".XXXXXX")
    assert(fd, temp)
    vim.uv.fs_close(fd)
    local ok, err = pcall(function()
        assert(vim.fn.writefile({ json }, temp) == 0, "Cannot write build commands")
        assert(vim.uv.fs_rename(temp, store_path))
    end)
    if not ok then
        vim.uv.fs_unlink(temp)
        error(err, 0)
    end
end

local function run_command(source, root, command)
    if vim.fn.isdirectory(root) == 0 then
        vim.notify("Missing build directory: " .. root, vim.log.levels.ERROR)
        return
    end
    if not api.nvim_buf_is_valid(source.buf) then
        vim.notify("Original build buffer was closed", vim.log.levels.ERROR)
        return
    end
    if api.nvim_win_is_valid(source.win) then
        api.nvim_set_current_win(source.win)
    end
    local expanded = api.nvim_buf_call(source.buf, function()
        return vim.fn.expandcmd(command)
    end)
    if vim.bo[source.buf].buftype == "terminal" then
        local job = vim.b[source.buf].terminal_job_id
        if not job or vim.fn.jobwait({ job }, 0)[1] ~= -1 then
            vim.notify("Build terminal has exited", vim.log.levels.ERROR)
            return
        end
        local clear = api.nvim_replace_termcodes("<C-e><C-u>", true, false, true)
        vim.b[source.buf].terminal_last_command = expanded
        api.nvim_chan_send(job, clear .. ("cd %s && %s\n"):format(vim.fn.shellescape(root), expanded))
        if api.nvim_get_current_buf() == source.buf then
            vim.cmd.startinsert()
        end
        return
    end
    local buf = require("user.x").open_terminal(root)
    vim.b[buf].terminal_last_command = expanded
    api.nvim_chan_send(vim.b[buf].terminal_job_id, expanded .. "\n")
end

local function open_backdrop(prompt)
    api.nvim_set_hl(0, "TelescopeBackdrop", { bg = "#000000", default = true })
    local buf = api.nvim_create_buf(false, true)
    vim.bo[buf].bufhidden = "wipe"
    local win = api.nvim_open_win(buf, false, {
        relative = "editor", row = 0, col = 0,
        width = vim.o.columns, height = vim.o.lines - vim.o.cmdheight,
        style = "minimal", focusable = false, zindex = 40,
    })
    vim.wo[win].fillchars = "eob: "
    vim.wo[win].winblend = 35
    vim.wo[win].winhighlight = "Normal:TelescopeBackdrop,EndOfBuffer:TelescopeBackdrop"
    api.nvim_create_autocmd("BufWipeout", {
        buffer = prompt,
        once = true,
        callback = function()
            if api.nvim_win_is_valid(win) then
                api.nvim_win_close(win, true)
            end
        end,
    })
end

local function pick_command(source, root, commands)
    local actions = require("telescope.actions")
    local opts = require("telescope.themes").get_ivy({
        border = false,
        previewer = false,
        layout_config = { height = math.min(#commands + 3, 12) },
    })
    require("telescope.pickers").new(opts, {
        prompt_title = "Build " .. root,
        finder = require("telescope.finders").new_table({ results = commands }),
        sorter = require("telescope.config").values.generic_sorter(opts),
        attach_mappings = function(prompt)
            open_backdrop(prompt)
            actions.select_default:replace(function()
                local entry = require("telescope.actions.state").get_selected_entry()
                if entry then
                    actions.close(prompt)
                    run_command(source, root, entry.value)
                end
            end)
            return true
        end,
    }):find()
end

local function track_headers(lines, orphans)
    api.nvim_buf_clear_namespace(0, headers, 0, -1)
    for row, line in ipairs(lines) do
        if vim.trim(line):match(header_pattern) then
            api.nvim_buf_set_extmark(0, headers, row - 1, 0, {
                end_col = #line, invalidate = true,
            })
        end
    end
    -- A saved block without a header stays editable until the buffer closes.
    for _, block in ipairs(orphans) do
        api.nvim_buf_set_extmark(0, headers, block.row - 1, 0, { right_gravity = false })
    end
end

local function render(view)
    local roots = vim.tbl_keys(view.projects)
    if not view.projects[view.dir] then
        table.insert(roots, view.dir)
    end
    table.sort(roots)
    local lines, cursor = {}, 1
    for _, root in ipairs(roots) do
        if #lines > 0 then
            table.insert(lines, "")
        end
        table.insert(lines, "[" .. root .. "]")
        if root == view.dir then
            cursor = #lines + 1
        end
        vim.list_extend(lines, view.projects[root] or { "" })
    end
    -- Undo must never bring commands from a previous directory back.
    local undo = vim.bo.undolevels
    vim.bo.undolevels = -1
    api.nvim_buf_set_lines(0, 0, -1, false, lines)
    vim.bo.undolevels = undo
    api.nvim_win_set_cursor(0, { cursor, 0 })
    track_headers(lines, {})
    vim.diagnostic.reset(errors, api.nvim_get_current_buf())
    vim.bo.modified = false
end

local function invalid(row, message)
    -- Leaving an acwrite buffer modified also stops :wq without raising an error.
    vim.bo.modified = true
    vim.diagnostic.set(errors, api.nvim_get_current_buf(), {
        { lnum = row - 1, col = 0, message = message, severity = vim.diagnostic.severity.ERROR },
    }, { virtual_text = true })
end

local function parse(lines, previous, selected)
    local sections, orphans = {}, {}
    local deleted = {}
    for _, mark in ipairs(api.nvim_buf_get_extmarks(0, headers, 0, -1, { details = true })) do
        local row, details = mark[2], mark[4]
        if not details.end_row or (details.invalid and details.end_row == row) then
            deleted[row + 1] = true
        end
    end
    local root, orphan, target
    for row, line in ipairs(lines) do
        local text = vim.trim(line)
        local path = text:match(header_pattern)
        if text == "" then
            root, orphan = nil, nil
            if deleted[row] then
                deleted[row + 1] = true
            end
        elseif path then
            root = vim.uv.fs_realpath(path) or path
            if sections[root] then
                return invalid(row, "Duplicate directory " .. root)
            end
            sections[root] = { row = row, commands = {} }
            orphan = nil
        elseif text == "[" or text:match("^%[[^%s%[]") or text:match("^/.*%]$") then
            return invalid(row, "Expected [/absolute/path]")
        elseif root then
            table.insert(sections[root].commands, text)
            if row == selected then
                target = { root = root, command = text }
            end
        else
            if not orphan then
                orphan = { row = row, commands = {} }
                table.insert(orphans, orphan)
            end
            table.insert(orphan.commands, text)
        end
    end

    -- A paste can replace multiple sections at once, losing individual marks.
    -- In that case only discard an exact match for a removed section.
    for _, block in ipairs(orphans) do
        local removed = deleted[block.row]
        for old_root, commands in pairs(previous) do
            if not sections[old_root] and vim.deep_equal(block.commands, commands) then
                removed = true
                break
            end
        end
        if not removed or (selected and selected >= block.row and selected < block.row + #block.commands) then
            return invalid(block.row, "Command has no directory header")
        end
    end

    local projects = {}
    for dir, section in pairs(sections) do
        local original = previous[dir]
        if vim.fn.isdirectory(dir) == 0 and (not original or
            (#section.commands > 0 and not vim.deep_equal(section.commands, original))) then
            return invalid(section.row, "Directory does not exist: " .. dir)
        end
        if #section.commands > 0 then
            projects[dir] = section.commands
        end
    end
    return projects, target, orphans
end

local function persist(previous, projects)
    local store = read_store()
    local changed = false
    for root, original in pairs(previous) do
        local project = store.projects[root]
        if not project or not vim.deep_equal(project.commands, original) then
            error("Build commands changed on disk for " .. root .. ". Reopen :Build to reload.", 0)
        end
    end
    for root, commands in pairs(projects) do
        if store.projects[root] and not previous[root] then
            error("Build commands already exist for " .. root .. " outside this view", 0)
        end
        changed = changed or not vim.deep_equal(previous[root], commands)
        store.projects[root] = store.projects[root] or {}
        store.projects[root].commands = commands
    end
    if changed then
        write_store(store)
    end
end

local function remove_pending(pending)
    local store = read_store()
    local changed = false
    for root, original in pairs(pending) do
        local project = store.projects[root]
        if project and vim.deep_equal(project.commands, original) then
            store.projects[root] = nil
            changed = true
        elseif project then
            vim.notify("Kept externally changed build commands for " .. root, vim.log.levels.WARN)
        end
    end
    if changed then
        write_store(store)
    end
end

local function save(view, selected)
    local lines = api.nvim_buf_get_lines(0, 0, -1, false)
    local previous = vim.tbl_extend("force", view.pending, view.projects)
    local projects, target, orphans = parse(lines, previous, selected)
    if not projects then
        return
    end
    local ok, err = pcall(persist, previous, projects)
    if not ok then
        return invalid(vim.fn.line("."), tostring(err))
    end
    -- Only sections still absent at the last successful save should be deleted.
    for root in pairs(projects) do
        previous[root] = nil
    end
    view.pending, view.projects = previous, projects
    track_headers(lines, orphans)
    vim.diagnostic.reset(errors, api.nvim_get_current_buf())
    vim.bo.modified = false
    return target
end

local function run_line()
    local view = views[api.nvim_get_current_buf()]
    local row = api.nvim_win_get_cursor(0)[1]
    local text = vim.trim(api.nvim_get_current_line())
    if text == "" then
        return
    end
    if text:match(header_pattern) then
        if vim.fn.getline(row + 1) ~= "" or row == api.nvim_buf_line_count(0) then
            api.nvim_buf_set_lines(0, row, row, false, { "" })
        end
        api.nvim_win_set_cursor(0, { row + 1, 0 })
        vim.cmd.startinsert()
        return
    end

    local target = save(view, row)
    if target then
        api.nvim_win_close(0, false)
        run_command(view.source, target.root, target.command)
    end
end

local function new_view()
    local buf = api.nvim_create_buf(false, true)
    local view = { pending = {} }
    views[buf] = view
    vim.bo[buf].buftype = "acwrite"
    vim.bo[buf].bufhidden = "wipe"
    api.nvim_buf_set_name(buf, "build://commands/" .. buf)
    api.nvim_create_autocmd("BufWriteCmd", {
        buffer = buf,
        callback = function() save(view) end,
    })
    api.nvim_create_autocmd("BufUnload", {
        buffer = buf,
        once = true,
        callback = function()
            views[buf] = nil
            if next(view.pending) then
                local ok, err = pcall(remove_pending, view.pending)
                if not ok then
                    vim.notify("Could not remove build entries: " .. tostring(err), vim.log.levels.WARN)
                end
            end
        end,
    })
    api.nvim_create_autocmd({ "TextChanged", "TextChangedI" }, {
        buffer = buf,
        callback = function() vim.diagnostic.reset(errors, buf) end,
    })
    vim.keymap.set("n", "<CR>", run_line, { buffer = buf, desc = "Save and run build command" })
    vim.keymap.set("n", ",", run_line, { buffer = buf, desc = "Save and run build command" })
    api.nvim_open_win(buf, true, {
        split = "below",
        win = -1,
        height = math.max(1, math.floor(vim.o.lines * 0.4)),
    })
    vim.bo.filetype = "build"
    vim.wo.cursorline = true
    vim.wo.wrap = false
    vim.cmd([[syntax match BuildDirectory /^\s*\[\/.*\]\s*$/]])
    vim.cmd("highlight default link BuildDirectory Directory")
    return view
end

local function source_buffer()
    return { buf = api.nvim_get_current_buf(), win = api.nvim_get_current_win() }
end

function M.menu()
    local source = source_buffer()
    local view = views[source.buf]
    local dir = view and view.dir or current_dir()
    for _, win in ipairs(api.nvim_tabpage_list_wins(0)) do
        local buf = api.nvim_win_get_buf(win)
        if views[buf] then
            view = views[buf]
            api.nvim_set_current_win(win)
            if vim.bo[buf].modified then
                return
            end
            if source.buf == buf then
                source = view.source
            end
            break
        end
    end

    local projects = {}
    for root, project in pairs(read_store().projects) do
        if (not view or not view.pending[root]) and (contains(root, dir) or contains(dir, root)) then
            projects[root] = project.commands
        end
    end
    view = view or new_view()
    view.source, view.dir, view.projects = source, dir, projects
    render(view)
end

function M.run()
    local dir = current_dir()
    local store = read_store()
    while dir do
        local project = store.projects[dir]
        if project and #project.commands > 0 then
            if #project.commands == 1 then
                run_command(source_buffer(), dir, project.commands[1])
            else
                pick_command(source_buffer(), dir, project.commands)
            end
            return
        end
        local parent = vim.fs.dirname(dir)
        if parent == dir then
            break
        end
        dir = parent
    end
    M.menu()
end

api.nvim_create_user_command("Build", M.menu, {})
vim.keymap.set("n", ",", M.run, { silent = true, desc = "Run nearest build command" })

return M
