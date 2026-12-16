-- Import each project's legacy marks once. Keep the old files as a backup.
return function(harpoon, root)
    local function read_json(path)
        if vim.fn.filereadable(path) ~= 1 then return {} end
        return vim.json.decode(table.concat(vim.fn.readfile(path), "\n"))
    end

    local info = harpoon:info()
    local path = info.paths.data_path .. "/" .. vim.fn.sha256(root) .. ".json"
    local saved = read_json(path)
    if saved[root] and saved[root][info.default_list_name] ~= nil then return end

    local marks = {}
    for _, directory in ipairs({ vim.fn.stdpath("config"), vim.fn.stdpath("data") }) do
        local legacy = read_json(directory .. "/harpoon.json")
        local project = legacy.projects and legacy.projects[root]
        if project and project.mark then
            marks = vim.tbl_deep_extend("force", marks, project.mark.marks or {})
        end
    end

    local list = harpoon:list()
    for index, mark in pairs(marks) do
        local filename = type(mark) == "string" and mark or mark.filename
        if filename and filename ~= "" then
            list:replace_at(tonumber(index), {
                value = filename,
                context = {
                    row = type(mark) == "table" and mark.row or 1,
                    col = type(mark) == "table" and mark.col or 0,
                },
            })
        end
    end
    harpoon:sync()
end
