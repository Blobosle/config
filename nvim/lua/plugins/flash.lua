return {
    {
        "folke/flash.nvim",
        commit = "5f0f270fdc7c5b0c21d903ee85b9cb06f2ac636a",
        event = "VeryLazy",
        ---@type Flash.Config
        opts = {
            modes = {
                char = {
                    enabled = false,
                },
            },
        },
        keys = {
            { "m", mode = { "n", "x", "o" }, function() require("flash").jump() end, desc = "Flash" },
            { "r", mode = "o", function() require("flash").remote() end, desc = "Remote Flash" },
        },
    }
}
