local ns = vim.api.nvim_create_namespace("netrw-jump")
local keys = "asdfghjklqwertyuiopzxcvbnm"

local function jump()
    local buf = vim.api.nvim_get_current_buf()
    local targets = {}
    for row = math.max(vim.fn.line("w0"), vim.w.netrw_bannercnt or 1), vim.fn.line("w$") do
        local line = vim.fn.getline(row)
        local length = vim.fn.strdisplaywidth(line)
        local cell = math.max(vim.w.netrw_liststyle == 2 and vim.b.netrw_cpf or length, 1)
        for column = 1, length, cell do
            local start = vim.fn.virtcol2col(0, row, column) - 1
            local stop = column + cell <= length and vim.fn.virtcol2col(0, row, column + cell) - 1 or #line
            local entry = line:sub(start + 1, stop):gsub("%s+$", "")
            if entry:find("%S") then
                targets[#targets + 1] = { row = row, col = start + #entry, start = start }
            end
        end
    end
    if #targets == 0 then return end

    local width = 1
    while (#keys) ^ width < #targets do width = width + 1 end
    for i, target in ipairs(targets) do
        local n, label = i - 1, ""
        for _ = 1, width do
            local digit = n % #keys + 1
            label = keys:sub(digit, digit) .. label
            n = math.floor(n / #keys)
        end
        target.label = label
    end

    vim.api.nvim_set_hl(0, "NetrwJumpLabel", { fg = "#888888" })
    local ok, selected = pcall(function()
        local prefix = ""
        while true do
            vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
            for _, target in ipairs(targets) do
                if target.label:sub(1, #prefix) == prefix then
                    vim.api.nvim_buf_set_extmark(buf, ns, target.row - 1, target.col, {
                        virt_text = { { " " .. target.label:sub(#prefix + 1), "NetrwJumpLabel" } },
                        virt_text_pos = "inline",
                    })
                end
            end
            vim.cmd("redraw")
            local key = vim.fn.getcharstr()
            if not keys:find(key, 1, true) then return end
            prefix = prefix .. key
            for _, target in ipairs(targets) do
                if target.label == prefix then return target end
            end
            if #prefix >= width then return end
        end
    end)
    vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
    vim.cmd("redraw")
    if ok and selected then
        vim.api.nvim_win_set_cursor(0, { selected.row, selected.start })
        vim.api.nvim_feedkeys(vim.keycode("<CR>"), "m", false)
    end
end

vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("NetrwJump", { clear = true }),
    pattern = "netrw",
    callback = function(ev)
        vim.keymap.set("n", "m", jump, { buffer = ev.buf, nowait = true, desc = "Open netrw jump target" })
    end,
})
