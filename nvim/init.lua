-- Keep netrw's directory mappings when Neovim loads its runtime plugins.
vim.g.loaded_nvim_dir_plugin = 1

require("config.lazy")

require("user")

_G.color = "onedark"

vim.cmd("set linebreak")
vim.cmd("set noruler")
vim.cmd("set expandtab ")
vim.cmd("set scrolloff=5")

vim.cmd("set tabstop=4")
vim.cmd("set shiftwidth=4")
vim.cmd("set softtabstop=4")

vim.cmd("set list")
vim.cmd("set ignorecase smartcase")
vim.cmd("set listchars=tab:>.,trail:•")

vim.cmd("colorscheme " .. _G.color)

vim.opt.hlsearch = true
vim.opt.incsearch = true
-- vim.opt.relativenumber = true
vim.opt.guicursor = ""
vim.opt.swapfile = false
vim.opt.signcolumn = "yes"
vim.opt.termguicolors = true
vim.opt.splitright = true

if vim.g.neovide then
    vim.g.neovide_scale_factor = 1.3;
    vim.g.neovide_cursor_animation_length = 0
    vim.g.neovide_cursor_trail_size = 0

    vim.g.neovide_transparency = 0.82
end
