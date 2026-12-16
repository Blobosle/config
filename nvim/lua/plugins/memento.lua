return {
    {
        "gaborvecsei/memento.nvim",

        lazy = false,

        keys = {
            { "<C-p>", function() require("memento").toggle() end, desc = "Memento: Toggle picker", mode = "n", silent = true },
            { "M",     function() require("memento").clear_history() end, desc = "Memento: Clear history", mode = "n", silent = true },
        },

        init = function()
            vim.g.memento_history = 50
        end,
        config = function()
            -- Scratch buffers have no <afile>; expanding it now raises E495.
            vim.api.nvim_clear_autocmds({ group = "AutoMementoGroup", event = "BufUnload" })
            vim.api.nvim_create_autocmd("BufUnload", {
                group = "AutoMementoGroup",
                callback = function(event)
                    if event.file ~= "" and vim.bo[event.buf].buftype == ""
                        and vim.fn.filereadable(event.file) == 1 then
                        require("memento").store_position()
                    end
                end,
            })
        end,
    },
}

