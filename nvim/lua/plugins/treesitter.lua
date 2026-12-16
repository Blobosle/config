return {
    {
        "nvim-treesitter/nvim-treesitter",
        branch = "master",
        commit = "cf12346a3414fa1b06af75c79faebe7f76df080a",
        lazy = false,
        init = function()
            require("user.treesitter-compat")
        end,
        build = function()
            require("nvim-treesitter.install").update({ with_sync = true })()
        end,
        opts = {
            ensure_installed = { "javascript", "sql", "tsx", "typescript" },
            highlight = {
                enable = true,
                disable = { "c" },
                additional_vim_regex_highlighting = false,
            },
        },
        config = function(_, opts)
            require("nvim-treesitter.configs").setup(opts)
        end,
    },
}
