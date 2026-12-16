return {
    {
        "mason-org/mason.nvim",
        build = ":MasonUpdate",
        opts = {},
    },
    {
        "mason-org/mason-lspconfig.nvim",
        dependencies = {
            "mason-org/mason.nvim",
            "neovim/nvim-lspconfig",
        },
        opts = {
            automatic_enable = false,
            ensure_installed = { "clangd", "ts_ls", "tailwindcss", "cmake", "protols" },
        },
    },
    {
        "neovim/nvim-lspconfig",
        event = { "BufReadPre", "BufNewFile" },
        config = function()
            local lsp = vim.lsp
            vim.diagnostic.config({ virtual_text = true })

            vim.api.nvim_create_autocmd("VimLeavePre", {
                group = vim.api.nvim_create_augroup("UserLspShutdown", { clear = true }),
                desc = "Terminate language servers that do not shut down within one second",
                callback = function()
                    -- Neovim's built-in exit handler requests graceful shutdown first.
                    local clients = lsp.get_clients({ _uninitialized = true })
                    local stopped = vim.wait(1000, function()
                        for _, client in ipairs(clients) do
                            if not client.rpc.is_closing() then
                                return false
                            end
                        end
                        return true
                    end, 20)

                    if not stopped then
                        for _, client in ipairs(clients) do
                            if not client.rpc.is_closing() then
                                client.rpc.terminate()
                            end
                        end
                    end
                end,
            })

            local home = vim.uv.os_homedir()
            home = vim.uv.fs_realpath(home) or vim.fs.normalize(home)

            for _, server in ipairs({ "tailwindcss", "ts_ls" }) do
                local root_dir = lsp.config[server].root_dir
                lsp.config(server, {
                    root_dir = function(bufnr, on_dir)
                        root_dir(bufnr, function(root)
                            if not root then
                                return
                            end

                            -- Preserve project detection without scanning the home or filesystem root.
                            local resolved = vim.uv.fs_realpath(root) or vim.fs.normalize(root)
                            if resolved == home or resolved == "/" then
                                return
                            end

                            on_dir(root)
                        end)
                    end,
                })
            end

            lsp.enable("clangd")
            lsp.enable("ts_ls")
            lsp.enable("tailwindcss")
            lsp.enable("cmake")
            lsp.enable("protols")
        end,
    },
}
