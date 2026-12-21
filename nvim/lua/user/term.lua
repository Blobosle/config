-- Opening shell whole screen
_G.cd_and_open_term = function()
    local original_dir = vim.fn.getcwd()
    vim.cmd('cd %:p:h')
    vim.cmd('term')

    vim.cmd('autocmd TermClose * ++once lua vim.cmd("cd ' .. original_dir .. '")')
end

local function is_dir(path)
    return path and path ~= "" and vim.fn.isdirectory(path) == 1
end

local function terminal_cwd(bufnr)
    if vim.bo[bufnr].buftype ~= "terminal" then
        return nil
    end

    local job_id = vim.b[bufnr].terminal_job_id
    if job_id then
        local pid = vim.fn.jobpid(job_id)
        if type(pid) == "number" and pid > 0 then
            local uv = vim.uv or vim.loop
            local ok, cwd = pcall(uv.fs_realpath, "/proc/" .. pid .. "/cwd")
            if ok and is_dir(cwd) then
                return cwd
            end

            if vim.fn.executable("lsof") == 1 then
                ok, cwd = pcall(vim.fn.systemlist, { "lsof", "-a", "-p", tostring(pid), "-d", "cwd", "-Fn" })
                if ok and vim.v.shell_error == 0 then
                    for _, line in ipairs(cwd) do
                        local dir = line:match("^n(.+)$")
                        if is_dir(dir) then
                            return dir
                        end
                    end
                end
            end
        end
    end

    local name = vim.api.nvim_buf_get_name(bufnr)
    local launch_dir = name:match("^term://(.-)//%d+:")
    if is_dir(launch_dir) then
        return launch_dir
    end

    return nil
end

_G.terminal_cwd = terminal_cwd

-- Only the terminal's active screen rewraps. Older scrollback keeps its rows.
local function find_terminal_row(row, text, first, lines)
    if row < first or not text or text == "" then
        return row
    end

    local match
    for i, line in ipairs(lines) do
        local n = math.min(#text, #line)
        if n > 0 and line:sub(1, n) == text:sub(1, n) then
            if match then
                return row -- Repeated output is ambiguous.
            end
            match = first + i - 1
        end
    end
    return match or row
end

-- A terminal UI can leave its prompt above a footer when we press Esc.
vim.api.nvim_create_autocmd("TermLeave", {
    callback = function()
        vim.w.terminal_prompt = { buf = vim.api.nvim_get_current_buf(), row = vim.fn.line(".") }
    end,
})

local function terminal_view(win, change)
    local buf = vim.api.nvim_win_get_buf(win)
    if vim.bo[buf].buftype ~= "terminal" then
        return
    end

    local view = vim.api.nvim_win_call(win, vim.fn.winsaveview)
    local last = vim.api.nvim_buf_line_count(buf)
    if view.lnum == last then
        return -- Keep following live output.
    end
    if change then -- Direct resize, no WinNewPre or WinClosed.
        view.topline = math.max(1, view.topline - change.topline)
    end
    local prompt = vim.w[win].terminal_prompt
    local height = vim.fn.winheight(win) - (change and change.height or 0)
    if prompt and prompt.buf == buf and prompt.row == view.lnum
        and view.topline + height - 1 >= last then
        return { buf = buf, follow = true }
    end
    return {
        buf = buf,
        view = view,
        top = vim.fn.getbufline(buf, view.topline)[1],
        cursor = vim.fn.getbufline(buf, view.lnum)[1],
    }
end

local function restore_terminal_view(win, saved, change)
    if vim.fn.winbufnr(win) ~= saved.buf or (win == vim.api.nvim_get_current_win() and vim.fn.mode() == "t") then
        return
    end
    vim.api.nvim_win_call(win, function()
        local view = saved.view
        if vim.fn.line(".") ~= math.min(view.lnum, vim.fn.line("$")) then
            return
        end
        local height = vim.fn.winheight(0)
        if change.width ~= 0 then
            local first = math.max(1, vim.fn.line("$") - 2 * height + change.height + 1)
            local lines = vim.fn.getline(first, "$")
            view.topline = find_terminal_row(view.topline, saved.top, first, lines)
            view.lnum = find_terminal_row(view.lnum, saved.cursor, first, lines)
        end
        -- Keep the top line on re-entry when the shorter window hides the cursor.
        local clipped = vim.w.terminal_clipped_cursor
        vim.w.terminal_clipped_cursor = nil
        if clipped and clipped.buf == saved.buf and clipped.top == view.topline and clipped.row == view.lnum then
            view.lnum, view.col = clipped.lnum, clipped.col
        end
        local last = view.topline + height - 1 - math.min(vim.o.scrolloff, math.floor(height / 2))
        if change.height ~= 0 and view.lnum > last then
            vim.w.terminal_clipped_cursor = {
                buf = saved.buf, top = view.topline, row = last, lnum = view.lnum, col = view.col,
            }
            view.lnum = last
        end
        vim.fn.winrestview(view)
    end)
end

-- Capture before reflow, but restore only once, when Neovim reports the resize.
local before_split = {}
vim.api.nvim_create_autocmd({ "WinNewPre", "WinClosed" }, {
    callback = function(ev)
        if ev.event == "WinClosed" and vim.api.nvim_win_get_config(tonumber(ev.match)).relative ~= "" then
            return
        end
        before_split = {}
        for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
            before_split[win] = terminal_view(win)
        end
    end,
})

vim.api.nvim_create_autocmd("WinScrolled", {
    callback = function()
        for id, change in pairs(vim.v.event) do
            if id ~= "all" and (change.width ~= 0 or change.height ~= 0) then
                local win = tonumber(id)
                local saved = before_split[win] or terminal_view(win, change)
                if saved and saved.follow and vim.api.nvim_win_get_buf(win) == saved.buf then
                    -- Let Neovim follow the bottom through the whole redraw, even
                    -- when the program repaints long after the split has opened.
                    vim.api.nvim_win_set_cursor(win, { vim.api.nvim_buf_line_count(saved.buf), 0 })
                elseif saved and saved.view then
                    -- The terminal can finish rewrapping after WinScrolled.
                    vim.defer_fn(function()
                        restore_terminal_view(win, saved, change)
                    end, 25)
                end
            end
        end
        before_split = {}
    end,
})

local function current_buffer_dir()
    local bufnr = vim.api.nvim_get_current_buf()
    local cwd = terminal_cwd(bufnr)
    if is_dir(cwd) then
        return cwd
    end

    local file_dir = vim.fn.expand("%:p:h")
    if is_dir(file_dir) then
        return file_dir
    end

    return vim.fn.getcwd()
end

-- Opening shell split screen
_G.cd_and_open_term_mod = function()
    return require("user.x").open_terminal(current_buffer_dir())
end

vim.api.nvim_set_keymap('n', 'Q', ':lua cd_and_open_term()<CR>', { noremap = true, silent = true })

vim.api.nvim_set_keymap('n', '<leader>q', ':lua _G.cd_and_open_term_mod()<CR>', { noremap = true, silent = true })

vim.api.nvim_set_keymap('t', '<C-q>', [[<C-\><C-n>i exit<CR>]], { noremap = true, silent = true })

-- Commands for cycling split selection with the new split screen shell instance
vim.api.nvim_set_keymap('n', '<S-CR>', '<C-w>w', { noremap = true, silent = true })
vim.api.nvim_set_keymap('t', '<S-CR>', '<C-\\><C-n><C-w>w', { noremap = true, silent = true })
vim.api.nvim_set_keymap('n', '<M-S-CR>', '<C-w>W', { noremap = true, silent = true })
vim.api.nvim_set_keymap('t', '<M-S-CR>', '<C-\\><C-n><C-w>W', { noremap = true, silent = true })

vim.api.nvim_create_autocmd("FileType", {
    pattern = "netrw",
    callback = function(args)
        vim.schedule(function()
            if not vim.api.nvim_buf_is_valid(args.buf) then
                return
            end

            pcall(vim.keymap.del, "n", "<S-CR>", { buffer = args.buf })
            pcall(vim.keymap.del, "n", "<M-S-CR>", { buffer = args.buf })

            vim.keymap.set("n", "<S-CR>", "<C-w>w", {
                buffer = args.buf,
                noremap = true,
                silent = true,
            })

            vim.keymap.set("n", "<M-S-CR>", "<C-w>W", {
                buffer = args.buf,
                noremap = true,
                silent = true,
            })
        end)
    end,
})


-- Skips unnecesary terminal instance closing sequence
vim.api.nvim_create_autocmd("TermClose", {
    pattern = "*",
    callback = function(args)
        vim.schedule(function()
            if vim.api.nvim_buf_is_valid(args.buf) then
                local success, err = pcall(vim.api.nvim_buf_delete, args.buf, { force = true })
                if not success then
                    vim.notify("Error deleting buffer: " .. err, vim.log.levels.ERROR)
                end
            end
        end)
    end,
})
