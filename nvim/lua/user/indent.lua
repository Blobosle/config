-- Keep display and cleanup in sync. Ordinary spaces, tabs, and line endings
-- are excluded; these ranges cover hidden controls and Unicode blanks.
local invisible_ranges = {
    { 0x0001, 0x0008 }, { 0x000B, 0x001F }, { 0x007F, 0x00A0 },
    { 0x00AD }, { 0x034F }, { 0x061C }, { 0x115F, 0x1160 },
    { 0x1680 }, { 0x17B4, 0x17B5 }, { 0x180B, 0x180F },
    { 0x2000, 0x200F }, { 0x2028, 0x202F }, { 0x205F, 0x206F },
    { 0x2800 }, { 0x3000 }, { 0x3164 }, { 0xFE00, 0xFE0F },
    { 0xFEFF }, { 0xFFA0 }, { 0xFFF0, 0xFFFB },
    { 0x1BCA0, 0x1BCA3 }, { 0x1D173, 0x1D17A },
    { 0xE0000, 0xE0FFF },
}
local invisible_chars = {}
for _, range in ipairs(invisible_ranges) do
    local first = string.format("\\U%08x", range[1])
    local last = range[2] and string.format("-\\U%08x", range[2]) or ""
    invisible_chars[#invisible_chars + 1] = first .. last
end
local invisible_pattern = "\\C\\%u0000\\|[" .. table.concat(invisible_chars) .. "]"

local function show_invisible_chars()
    vim.wo.conceallevel = 2
    vim.wo.concealcursor = "nvc"
    if not vim.w.invisible_chars_match then
        vim.w.invisible_chars_match = vim.fn.matchadd("Conceal", invisible_pattern, 10, -1, { conceal = "@" })
    end
end

vim.api.nvim_create_autocmd({ "BufWinEnter", "WinEnter" }, {
    callback = show_invisible_chars,
})
show_invisible_chars()

-- Reveal Markdown formatting throughout the document while typing.
vim.api.nvim_create_autocmd({ "InsertEnter", "InsertLeave" }, {
    callback = function(event)
        -- Keep formatting visible during one-shot Normal commands such as <C-o>gk.
        if vim.bo.filetype == "markdown" and vim.fn.mode(1) ~= "niI" then
            vim.wo.conceallevel = event.event == "InsertEnter" and 0 or 2
        end
    end,
})

-- Remove hidden characters and trailing whitespace, preserving the txt exception.
vim.api.nvim_create_autocmd("BufWritePre", {
    pattern = "*",
    callback = function()
        local filetype = vim.bo.filetype
        if filetype ~= "txt" then
            local view = vim.fn.winsaveview()
            vim.cmd("silent keepjumps keeppatterns %s/" .. invisible_pattern .. "//ge")
            vim.cmd([[silent keepjumps keeppatterns %s/\s\+$//e]])
            vim.fn.winrestview(view)
        end
    end,
})

-- Sets tabs instead of spaces for Makefiles
vim.api.nvim_create_autocmd("FileType", {
  pattern = "make",
  callback = function()
    vim.opt_local.expandtab  = false
    vim.opt_local.tabstop   = 8
    vim.opt_local.shiftwidth= 8
    vim.opt_local.softtabstop = 8
  end,
})

-- Sets space indentation to 2 for specific file types
-- vim.api.nvim_create_autocmd("FileType", {
--     pattern = { "c" },
--     callback = function()
--         local fname = vim.fn.expand("%:p")
--         local pd1 = vim.fn.expand("~/Purdue/")
--         local pd2 = vim.fn.expand("~/Desktop/Purdue/")
--
--         if fname:sub(1, #pd1) ~= pd1 and fname:sub(1, #pd2) ~= pd2 then
--             return
--         end
--
--         vim.opt_local.tabstop    = 2
--         vim.opt_local.shiftwidth = 2
--         vim.opt_local.expandtab  = true
--     end,
-- })
