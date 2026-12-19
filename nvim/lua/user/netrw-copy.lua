-- Copy netrw entries as Finder items, paste files or images into netrw,
-- and copy other selections as text.
local copy_script = [[
ObjC.import('AppKit');

function run(argv) {
    const urls = $.NSMutableArray.alloc.init;
    argv.forEach(function(path) {
        urls.addObject($.NSURL.fileURLWithPath($(path)));
    });
    const clipboard = $.NSPasteboard.generalPasteboard;
    clipboard.clearContents;
    if (!clipboard.writeObjects(urls)) {
        throw new Error('Could not write the file URLs to the clipboard');
    }
    // Let macOS finish publishing every item before this process exits.
    $.NSRunLoop.currentRunLoop.runUntilDate($.NSDate.dateWithTimeIntervalSinceNow(0.2));
}
]]

local paste_script = [[
ObjC.import('AppKit');

function clipboardPNG(clipboard) {
    for (const type of ['public.png', 'public.tiff', 'public.jpeg', 'org.webmproject.webp']) {
        const data = clipboard.dataForType($(type));
        if (data.isNil()) continue;
        const bitmap = $.NSBitmapImageRep.imageRepWithData(data);
        if (bitmap.isNil()) continue;
        if (type === 'public.png') return data;
        const png = bitmap.representationUsingTypeProperties($.NSBitmapImageFileTypePNG, $.NSDictionary.dictionary);
        if (!png.isNil()) return png;
    }
    throw new Error('Clipboard contains no files, folders, or supported images');
}

function run(argv) {
    const manager = $.NSFileManager.defaultManager;
    const directory = $.NSURL.fileURLWithPath($(argv[0]));
    const isDirectory = Ref();
    if (!manager.fileExistsAtPathIsDirectory(directory.path, isDirectory) || !isDirectory[0]) {
        throw new Error('The destination directory no longer exists');
    }

    const options = $.NSMutableDictionary.alloc.init;
    options.setObjectForKey($.NSNumber.numberWithBool(true), $.NSPasteboardURLReadingFileURLsOnlyKey);
    const clipboard = $.NSPasteboard.generalPasteboard;
    const urls = clipboard.readObjectsForClassesOptions($([$.NSURL]), options);
    // Prefer Finder files even when the clipboard also offers an image preview.
    if (urls.isNil() || Number(urls.count) === 0) {
        const png = clipboardPNG(clipboard);
        for (let i = 0; ; i++) {
            const name = argv[1] + (i ? '-' + i : '') + '.png';
            const target = directory.URLByAppendingPathComponent($(name));
            const error = $();
            if (png.writeToURLOptionsError(target, $.NSDataWritingWithoutOverwriting, error)) {
                return JSON.stringify({ copied: 1, failures: [], paths: [ObjC.unwrap(target.path)] });
            }
            if (error.code !== $.NSFileWriteFileExistsError) {
                throw new Error(ObjC.unwrap(error.localizedDescription));
            }
        }
    }

    const destinationPath = ObjC.unwrap(directory.URLByResolvingSymlinksInPath.path);
    const result = { copied: 0, failures: [], paths: [] };
    for (let i = 0; i < urls.count; i++) {
        const source = urls.objectAtIndex(i);
        const name = ObjC.unwrap(source.lastPathComponent);
        const sourcePath = ObjC.unwrap(source.URLByResolvingSymlinksInPath.path).replace(/\/+$/, '');
        // Resolve symlinks so a path to a descendant cannot cause a recursive copy.
        if (destinationPath === sourcePath || destinationPath.indexOf(sourcePath + '/') === 0) {
            result.failures.push(name + ': cannot copy a folder into itself');
            continue;
        }

        const target = directory.URLByAppendingPathComponent(source.lastPathComponent);
        const error = $();
        // FileManager copies folders recursively and refuses to replace existing items.
        if (manager.copyItemAtURLToURLError(source, target, error)) {
            result.copied++;
            result.paths.push(ObjC.unwrap(target.path));
        } else {
            result.failures.push(name + ': ' + ObjC.unwrap(error.localizedDescription));
        }
    }
    return JSON.stringify(result);
}
]]

local function notify(message, level)
    if not level and type(_G.UserShowTopMessage) == "function" then
        _G.UserShowTopMessage(message)
    else
        vim.notify(message, level or vim.log.levels.INFO)
    end
end

local paste_running = false
local paste_history = {}
local redo_history = {}

local function refresh_netrw(win, buf, dir)
    -- Only refresh the original window if it still shows the destination.
    if vim.api.nvim_win_is_valid(win) and vim.api.nvim_win_get_buf(win) == buf
        and vim.bo[buf].filetype == "netrw" and vim.b[buf].netrw_curdir == dir then
        local refreshed, err = pcall(vim.api.nvim_win_call, win, function()
            local view = vim.fn.winsaveview()
            vim.fn["netrw#Explore"](0, 0, 0, dir)
            view.lnum = math.min(view.lnum, vim.api.nvim_buf_line_count(0))
            vim.fn.winrestview(view)
        end)
        if not refreshed then
            notify("Could not refresh netrw: " .. tostring(err), vim.log.levels.WARN)
        end
    end
end

local function undo_paste(redo)
    if vim.bo.filetype ~= "netrw" then return end
    if paste_running then
        notify("Paste is still running", vim.log.levels.WARN)
        return
    end
    local dir = vim.b.netrw_curdir
    local histories = redo and redo_history or paste_history
    local history = dir and histories[dir]
    local items = history and history[#history]
    if not items then
        notify("No paste to " .. (redo and "redo" or "undo") .. " in this directory")
        return
    end

    local moved, failures = {}, {}
    for i = #items, 1, -1 do
        local item = items[i]
        local from, to = item.path, item.backup
        if redo then from, to = to, from end
        -- Preserve the pasted items for redo, and never replace existing items.
        if vim.fn.getftype(to) == "" and vim.fn.rename(from, to) == 0 then
            table.insert(moved, 1, table.remove(items, i))
        else
            table.insert(failures, item.path)
        end
    end
    if #items == 0 then table.remove(history) end
    if #moved > 0 then
        local destination = redo and paste_history or redo_history
        destination[dir] = destination[dir] or {}
        table.insert(destination[dir], moved)
    end
    refresh_netrw(vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf(), dir)
    local message = ("%s paste of %d %s"):format(redo and "Redid" or "Undid",
        #moved, #moved == 1 and "item" or "items")
    if #failures > 0 then
        notify(message .. "\nCould not move:\n" .. table.concat(failures, "\n"), vim.log.levels.WARN)
    else
        notify(message)
    end
end

local function paste_items()
    if vim.bo.filetype ~= "netrw" then return end
    local dir = vim.b.netrw_curdir
    if not dir or dir == "" or dir:match("^%a[%w+.-]*://") then
        notify("Paste requires a local directory", vim.log.levels.WARN)
        return
    end
    if vim.fn.has("macunix") ~= 1 or vim.fn.executable("osascript") ~= 1 then
        notify("Paste requires macOS and osascript", vim.log.levels.WARN)
        return
    end
    if paste_running then
        notify("Paste is still running", vim.log.levels.WARN)
        return
    end

    -- Capture the destination before starting; browsing elsewhere must not redirect the copy.
    local win, buf = vim.api.nvim_get_current_win(), vim.api.nvim_get_current_buf()
    paste_running = true
    local command = { "osascript", "-l", "JavaScript", "-e", paste_script, dir, os.date("image-%Y%m%d-%H%M%S") }
    local started, err = pcall(vim.system, command, {
        text = true,
    }, function(result)
        vim.schedule(function()
            paste_running = false
            refresh_netrw(win, buf, dir)
            if result.code ~= 0 then
                notify("Paste failed: " .. vim.trim(result.stderr or ""), vim.log.levels.ERROR)
                return
            end
            local decoded, report = pcall(vim.json.decode, result.stdout or "")
            if not decoded or type(report) ~= "table" or type(report.copied) ~= "number"
                or type(report.failures) ~= "table" or type(report.paths) ~= "table" then
                notify("Paste returned an invalid result", vim.log.levels.ERROR)
                return
            end
            if #report.paths > 0 then
                paste_history[dir] = paste_history[dir] or {}
                -- Neovim removes these temporary backups when the session exits.
                table.insert(paste_history[dir], vim.tbl_map(function(path)
                    return { path = path, backup = vim.fn.tempname() }
                end, report.paths))
                redo_history[dir] = nil
            end
            local message = ("Pasted %d %s"):format(report.copied, report.copied == 1 and "item" or "items")
            if #report.failures > 0 then
                notify(message .. "\nSkipped:\n" .. table.concat(report.failures, "\n"), vim.log.levels.WARN)
            else
                notify(message)
            end
        end)
    end)
    if not started then
        paste_running = false
        notify("Paste failed: " .. tostring(err), vim.log.levels.ERROR)
    end
end

-- Terminal Cmd-V sends a paste event rather than a <D-v> keypress.
-- Consume every chunk of a netrw paste, even if the user changes buffers mid-stream.
local previous_paste = vim.paste
local netrw_paste = false
vim.paste = function(lines, phase)
    if phase == -1 or phase == 1 then
        netrw_paste = vim.bo.filetype == "netrw"
            and vim.api.nvim_get_mode().mode == "n" and vim.fn.getcmdtype() == ""
        if netrw_paste then paste_items() end
    end
    if netrw_paste then
        if phase == -1 or phase == 3 then netrw_paste = false end
        return true
    end
    return previous_paste(lines, phase)
end

local function selected_path()
    local dir = vim.b.netrw_curdir
    if not dir or dir:match("^%a[%w+.-]*://") then
        return nil
    end

    local banner_end = vim.w.netrw_bannercnt or vim.b.netrw_bannercnt or 1
    if vim.fn.line(".") < banner_end or vim.fn.getline("."):match("^%s*$") then
        return nil
    end

    -- Let netrw interpret thin, long, wide, and tree listings.
    local name = vim.fn["netrw#Call"]("NetrwGetWord")
    if name == "" or name == "./" or name == "../" then
        return nil
    end

    local path
    if vim.w.netrw_liststyle == 3 and vim.w.netrw_treetop then
        path = vim.fn["netrw#Call"]("NetrwTreePath", vim.w.netrw_treetop)
        -- TreePath includes directories and displayed symlinks, but not files.
        if name:sub(-1) ~= "/" and not vim.fn.getline("."):find("\t -->", 1, true) then
            path = vim.fs.joinpath(path, name)
        end
    else
        path = vim.fs.joinpath(dir, name)
    end

    path = vim.fn.fnamemodify(path, ":p")
    local stat = (vim.uv or vim.loop).fs_lstat((path:gsub("/+$", "")))
    if not stat or (stat.type ~= "file" and stat.type ~= "directory" and stat.type ~= "link") then
        return nil
    end
    return path
end

local function selected_paths(regions)
    if vim.bo.filetype ~= "netrw" then
        return nil
    end

    local paths, seen = {}, {}
    local function add(row, col)
        vim.api.nvim_win_set_cursor(0, { row, col - 1 })
        local path = selected_path()
        if not path then return end
        if not seen[path] then
            seen[path] = true
            paths[#paths + 1] = path
        end
    end

    for _, region in ipairs(regions) do
        local first, last = region[1], region[2]
        local row = first[2]
        local line = vim.fn.getline(row)
        local start_col, end_col = first[3], last[3]
        -- Skip non-entry rows without discarding valid entries elsewhere.
        if start_col > 0 and not line:sub(start_col, end_col):match("^%s*$") then
            local width = vim.b.netrw_cpf
            if vim.w.netrw_liststyle == 2 and width and width > 0 then
                -- Wide listings can contain several selected entries on one row.
                local line_width = vim.fn.strdisplaywidth(line)
                for screen_col = 1, line_width, width do
                    local col = vim.fn.virtcol2col(0, row, screen_col)
                    local next_col = screen_col + width > line_width and #line + 1
                        or vim.fn.virtcol2col(0, row, screen_col + width)
                    local cell_end = next_col - 1
                    local entry = line:sub(col, cell_end):gsub("%s+$", "")
                    if entry ~= "" and col <= end_col and col + #entry - 1 >= start_col then
                        add(row, col)
                    end
                end
            else
                add(row, start_col)
            end
        end
    end
    return #paths > 0 and paths or nil
end

local function copy_selection()
    local mode = vim.fn.mode()
    local visual = mode == "v" or mode == "V" or mode == "\22"
    local text, regions, regtype
    local view = vim.fn.winsaveview()
    if visual then
        local first, last = vim.fn.getpos("v"), vim.fn.getpos(".")
        local options = { type = mode }
        text = vim.fn.getregion(first, last, options)
        regions = vim.fn.getregionpos(first, last, options)
        regtype = mode
        vim.cmd.normal({ args = { vim.keycode("<Esc>") }, bang = true })
    else
        text = { vim.fn.getline(".") }
        local pos = vim.fn.getpos(".")
        regions = { { pos, pos } }
        regtype = "V"
    end

    -- Normal mode copies the entry under the cursor, including whitespace in its name.
    local ok, paths
    if not visual and vim.bo.filetype == "netrw" then
        ok, paths = pcall(function()
            local path = selected_path()
            return path and { path } or nil
        end)
    else
        ok, paths = pcall(selected_paths, regions)
    end
    vim.fn.winrestview(view)
    if not ok then
        notify("Could not read the netrw selection: " .. tostring(paths), vim.log.levels.ERROR)
        return
    end
    if not paths then
        local copied, err = pcall(vim.fn.setreg, "+", text, regtype)
        if not copied then
            notify("Copy failed: " .. tostring(err), vim.log.levels.ERROR)
            return
        end
        notify("Copied text")
        return
    end

    if vim.fn.has("macunix") ~= 1 or vim.fn.executable("osascript") ~= 1 then
        notify("Finder copy requires macOS and osascript", vim.log.levels.WARN)
        return
    end

    -- Pass paths as arguments, never as shell or JavaScript source.
    local command = { "osascript", "-l", "JavaScript", "-e", copy_script }
    vim.list_extend(command, paths)
    local started, err = pcall(vim.system, command, {
        text = true,
    }, function(result)
        vim.schedule(function()
            if result.code ~= 0 then
                notify("Finder copy failed: " .. vim.trim(result.stderr or ""), vim.log.levels.ERROR)
                return
            end
            notify(("Copied %d %s"):format(#paths, #paths == 1 and "item" or "items"))
        end)
    end)
    if not started then
        notify("Finder copy failed: " .. tostring(err), vim.log.levels.ERROR)
    end
end

vim.keymap.set({ "n", "x" }, "<C-S-c>", copy_selection, {
    silent = true,
    desc = "Copy netrw items or selected text",
})

local function map_paste(buf)
    vim.keymap.set("n", "<D-v>", paste_items, {
        buffer = buf,
        silent = true,
        desc = "Paste files or an image into the netrw directory",
    })
    vim.keymap.set("n", "<D-z>", undo_paste, {
        buffer = buf,
        silent = true,
        desc = "Undo the last paste in the netrw directory",
    })
    vim.keymap.set("n", "<D-S-z>", function() undo_paste(true) end, {
        buffer = buf,
        silent = true,
        desc = "Redo the last paste in the netrw directory",
    })
end

vim.api.nvim_create_autocmd("FileType", {
    group = vim.api.nvim_create_augroup("UserNetrwFinderPaste", { clear = true }),
    pattern = "netrw",
    callback = function(ev) map_paste(ev.buf) end,
})

-- Also support sourcing this file while netrw buffers are already open.
for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.bo[buf].filetype == "netrw" then map_paste(buf) end
end
