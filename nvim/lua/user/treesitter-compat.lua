-- Neovim 0.12 removed opts.all=false. Restore its single-node callback
-- convention for legacy query handlers used by Treesitter and Yati.
if vim.fn.has("nvim-0.12") == 1 then
    local query = vim.treesitter.query
    for _, method in ipairs({ "add_predicate", "add_directive" }) do
        local register = query[method]
        query[method] = function(name, handler, opts)
            if type(opts) == "table" and opts.all == false then
                local legacy_handler = handler
                handler = function(match, ...)
                    local nodes = {}
                    for id, captures in pairs(match) do
                        nodes[id] = captures[#captures]
                    end
                    return legacy_handler(nodes, ...)
                end
            end
            return register(name, handler, opts)
        end
    end
end

return {}
