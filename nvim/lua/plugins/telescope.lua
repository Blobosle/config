local function buf_dir()
    local d = vim.fn.expand('%:p:h')
    if d == nil or d == '' then d = vim.fn.getcwd() end
    return d
end

local function find_command()
    if vim.fn.executable('rg') == 1 then
        return { 'rg', '--files', '--color', 'never' }
    end
    if vim.fn.executable('fd') == 1 then
        return { 'fd', '--type', 'f', '--color', 'never' }
    end
    if vim.fn.executable('fdfind') == 1 then
        return { 'fdfind', '--type', 'f', '--color', 'never' }
    end
    if vim.fn.executable('find') == 1 and vim.fn.has('win32') == 0 then
        return { 'find', '.', '-type', 'f' }
    end
    if vim.fn.executable('where') == 1 then
        return { 'where', '/r', '.', '*' }
    end
end

local function find_dirs_command()
    if vim.fn.executable('fd') == 1 then
        return {
            'fd',
            '--type', 'd',
            '--strip-cwd-prefix',
            '--exclude', 'node_modules',
            '--exclude', '.git',
            '.',
        }
    end
    if vim.fn.executable('fdfind') == 1 then
        return {
            'fdfind',
            '--type', 'd',
            '--strip-cwd-prefix',
            '--exclude', 'node_modules',
            '--exclude', '.git',
            '.',
        }
    end
    if vim.fn.executable('find') == 1 and vim.fn.has('win32') == 0 then
        return {
            'find',
            '.',
            '(',
            '-name', 'node_modules',
            '-o',
            '-name', '.git',
            ')',
            '-prune',
            '-o',
            '-mindepth', '1',
            '-type', 'd',
            '-print',
        }, true
    end
end

local function file_entry_maker(opts, cwd)
    return require('telescope.make_entry').gen_from_file(vim.tbl_extend('force', opts or {}, {
        cwd = cwd,
    }))
end

local function parent_aware_file_sorter(opts, strip_prompt)
    local sorter = require('telescope.config').values.file_sorter(opts)
    local highlighter = sorter.highlighter

    if highlighter then
        sorter.highlighter = function(_, prompt, display)
            return highlighter(sorter, strip_prompt(prompt), display)
        end
    end

    return sorter
end

local function parent_prompt_parts(prompt)
    local levels = 0
    local rest = prompt or ''

    while rest:sub(1, 2) == '..' do
        levels = levels + 1
        rest = rest:sub(3)

        if rest:sub(1, 1) == '/' then
            rest = rest:sub(2)
        elseif rest:sub(1, 1) ~= '.' then
            break
        end
    end

    return levels, rest
end

local function prompt_cwd(base_cwd, levels)
    local next_cwd = base_cwd

    for _ = 1, levels do
        next_cwd = vim.fn.fnamemodify(next_cwd, ':h')
    end

    return next_cwd
end

local function open_backdrop(prompt_bufnr)
    vim.api.nvim_set_hl(0, 'TelescopeBackdrop', { bg = '#000000', default = true })

    local bufnr = vim.api.nvim_create_buf(false, true)
    local winid = vim.api.nvim_open_win(bufnr, false, {
        relative = 'editor',
        row = 0,
        col = 0,
        width = vim.o.columns,
        height = vim.o.lines - vim.o.cmdheight,
        style = 'minimal',
        focusable = false,
        zindex = 40,
    })

    vim.bo[bufnr].bufhidden = 'wipe'
    vim.wo[winid].fillchars = 'eob: '
    vim.wo[winid].winblend = 35
    vim.wo[winid].winhighlight = 'Normal:TelescopeBackdrop,EndOfBuffer:TelescopeBackdrop'

    vim.api.nvim_create_autocmd('BufWipeout', {
        buffer = prompt_bufnr,
        once = true,
        callback = function()
            if vim.api.nvim_win_is_valid(winid) then
                vim.api.nvim_win_close(winid, true)
            end
        end,
    })
end

local function ivy_opts(opts)
    return require('telescope.themes').get_ivy(vim.tbl_extend('force', {
        border = false,
    }, opts or {}))
end

local function find_files_with_parent()
    local cwd = buf_dir()
    local current_finder_key = cwd
    local command = find_command()
    local picker

    local function prompt_without_parent(prompt)
        local _, rest = parent_prompt_parts(prompt)
        return rest
    end

    local function prompt_parent_cwd(prompt)
        local levels = parent_prompt_parts(prompt)
        return prompt_cwd(cwd, levels)
    end

    local function update_picker_cwd(next_cwd)
        if picker then
            picker.cwd = next_cwd
        end
    end

    local opts = ivy_opts({
        cwd = cwd,
        attach_mappings = function(prompt_bufnr)
            open_backdrop(prompt_bufnr)
            picker = require('telescope.actions.state').get_current_picker(prompt_bufnr)
            return true
        end,
        on_input_filter_cb = function(prompt)
            if not command then
                return { prompt = prompt }
            end

            local next_finder_key = prompt_parent_cwd(prompt)
            if next_finder_key == current_finder_key then
                return {
                    prompt = prompt_without_parent(prompt),
                }
            end

            current_finder_key = next_finder_key
            update_picker_cwd(next_finder_key)

            return {
                prompt = prompt_without_parent(prompt),
                updated_finder = require('telescope.finders').new_oneshot_job(command, {
                    cwd = next_finder_key,
                    entry_maker = file_entry_maker(opts, next_finder_key),
                }),
            }
        end,
    })

    opts.entry_maker = file_entry_maker(opts, cwd)
    opts.sorter = parent_aware_file_sorter(opts, prompt_without_parent)

    require('telescope.builtin').find_files(opts)
end

local function parent_prefix_levels(prefix)
    local normalized = prefix:gsub('/+$', '')
    if normalized == '' or normalized:match('//') then
        return nil
    end

    local levels = 0
    for segment in normalized:gmatch('[^/]+') do
        if segment ~= '..' then
            return nil
        end

        levels = levels + 1
    end

    if levels == 0 then
        return nil
    end

    return levels
end

local function grep_parent_prompt_parts(prompt)
    local prefix, rest = prompt:match('^(%S+)%s+(.*)$')
    if not prefix then
        return 0, prompt
    end

    local levels = parent_prefix_levels(prefix)
    if not levels then
        return 0, prompt
    end

    return levels, rest
end

local function grep_entry_maker(opts, cwd)
    return require('telescope.make_entry').gen_from_vimgrep(vim.tbl_extend('force', opts or {}, {
        cwd = cwd,
    }))
end

local function live_grep_args_with_parent()
    local prompt_parser = require('telescope-live-grep-args.prompt_parser')
    local pickers = require('telescope.pickers')
    local finders = require('telescope.finders')
    local sorters = require('telescope.sorters')
    local conf = require('telescope.config').values

    local cwd = buf_dir()
    local current_finder_key = cwd
    local picker

    local opts = ivy_opts({
        auto_quoting = true,
        cwd = cwd,
        vimgrep_arguments = conf.vimgrep_arguments,
    })

    local function cmd_generator(prompt)
        if not prompt or prompt == '' then
            return nil
        end

        local args = vim.deepcopy(opts.vimgrep_arguments)
        vim.list_extend(args, prompt_parser.parse(prompt, opts.auto_quoting))
        vim.list_extend(args, opts.search_dirs or {})
        return args
    end

    opts.entry_maker = grep_entry_maker(opts, cwd)
    local sorter = sorters.highlighter_only(opts)
    local highlighter = sorter.highlighter
    if highlighter then
        sorter.highlighter = function(_, prompt, display)
            local _, rest = grep_parent_prompt_parts(prompt)
            return highlighter(sorter, rest, display)
        end
    end

    opts.on_input_filter_cb = function(prompt)
        local levels, rest = grep_parent_prompt_parts(prompt)
        local next_finder_key = prompt_cwd(cwd, levels)

        if next_finder_key == current_finder_key then
            return { prompt = rest }
        end

        current_finder_key = next_finder_key
        if picker then
            picker.cwd = next_finder_key
        end

        return {
            prompt = rest,
            updated_finder = finders.new_job(
                cmd_generator,
                grep_entry_maker(opts, next_finder_key),
                opts.max_results,
                next_finder_key
            ),
        }
    end

    pickers.new(opts, {
        prompt_title = 'Live Grep (Args)',
        finder = finders.new_job(cmd_generator, opts.entry_maker, opts.max_results, cwd),
        previewer = conf.grep_previewer(opts),
        sorter = sorter,
        attach_mappings = function(prompt_bufnr)
            open_backdrop(prompt_bufnr)
            picker = require('telescope.actions.state').get_current_picker(prompt_bufnr)
            return true
        end,
    }):find()
end

local function find_dirs_here()
    local pickers = require("telescope.pickers")
    local finders = require("telescope.finders")
    local make_entry = require("telescope.make_entry")
    local conf = require("telescope.config").values

    local cwd = buf_dir()
    local current_finder_key = cwd
    local command, strip_find_prefix = find_dirs_command()
    local picker

    local function dir_entry_maker(next_cwd)
        local entry_maker = make_entry.gen_from_file({
            cwd = next_cwd,
        })

        return function(line)
            return entry_maker(line:gsub("^%./", ""))
        end
    end

    local function finder_opts(next_cwd)
        local next_opts = {
            cwd = next_cwd,
        }

        if strip_find_prefix then
            next_opts.entry_maker = dir_entry_maker(next_cwd)
        end

        return next_opts
    end

    local opts = ivy_opts({
        cwd = cwd,
        attach_mappings = function(prompt_bufnr)
            open_backdrop(prompt_bufnr)
            picker = require('telescope.actions.state').get_current_picker(prompt_bufnr)
            return true
        end,
        on_input_filter_cb = function(prompt)
            local levels, rest = parent_prompt_parts(prompt)
            local next_finder_key = prompt_cwd(cwd, levels)

            if next_finder_key == current_finder_key then
                return { prompt = rest }
            end

            current_finder_key = next_finder_key
            if picker then
                picker.cwd = next_finder_key
            end

            return {
                prompt = rest,
                updated_finder = finders.new_oneshot_job(command, finder_opts(next_finder_key)),
            }
        end,
    })

    pickers.new(opts, {
        prompt_title = "Directories",
        finder = finders.new_oneshot_job(command, finder_opts(cwd)),
        sorter = conf.generic_sorter({}),
    }):find()
end

return {
    'nvim-telescope/telescope.nvim',
    tag = 'v0.2.1',
    dependencies = {
        'nvim-lua/plenary.nvim',
        { "nvim-telescope/telescope-live-grep-args.nvim", version = "^1.0.0" },
    },
    config = function()
        require('telescope').load_extension('live_grep_args')
    end,
    keys = {
        { "<C-f>", function()
                find_files_with_parent()
            end,
            desc = "Telescope find files (here)"
        },

        { "<C-g>", function()
                live_grep_args_with_parent()
            end,
            desc = "Telescope grep (args) here"
        },

        { "<leader>f", function()
                find_dirs_here()
            end,
            desc = "Telescope find directories (here)"
        },
    },
}
