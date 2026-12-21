local function render_tables(ctx)
    local marks = require("render-markdown.handler.markdown").parse(ctx)
    local str = require("render-markdown.lib.str")

    for i = 1, #marks do
        local mark = marks[i]
        local lines = mark.replace
        if lines then
            -- The plugin reveals fully virtual rows under the cursor. Keep the
            -- first line on the buffer row and virtualize only its continuation.
            local row = mark.start_row
            mark.replace = nil
            mark.start_col = 0
            mark.opts = {
                virt_text = lines[1],
                virt_text_pos = "overlay",
                virt_lines = vim.list_slice(lines, 2),
                priority = 200,
            }

            -- Prevent the source from wrapping a second time behind the overlay.
            local source = vim.api.nvim_buf_get_lines(ctx.buf, row, row + 1, false)[1]
            local cut = #str.sub(source, 1, str.line_width(lines[1]) - 1)
            if cut < #source then
                marks[#marks + 1] = {
                    modes = mark.modes,
                    conceal = true,
                    start_row = row,
                    start_col = cut,
                    opts = { end_col = #source, conceal = "", priority = 200 },
                }
            end
        end
    end
    return marks
end

return {
    "MeanderingProgrammer/render-markdown.nvim",
    ft = "markdown",
    opts = {
        render_modes = {},
        custom_handlers = { markdown = { parse = render_tables } },
        pipe_table = {
            render_modes = { "n", "v", "V", "\22", "c" },
            filler = "Normal",
        },
        anti_conceal = { enabled = false },
        win_options = {
            conceallevel = { default = 0, rendered = 2 },
            concealcursor = { default = "nvc", rendered = "nvc" },
        },
    },
}
