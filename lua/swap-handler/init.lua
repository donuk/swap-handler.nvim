-- swap-handler.nvim: when a swap file exists, open the file read-only with
-- the recovered swap contents in a diff split. When the diff is closed, offer
-- to delete the swap file.
local M = {}

M.config = {
	-- Intercept swap file warnings and open the diff automatically.
	auto = true,
	-- Normal-mode key that closes the swap diff window. false to disable.
	close_key = "q",
}

local pending = {}

local function real(path)
	return vim.uv.fs_realpath(path) or path
end

local function swaps_for(buf)
	local file = real(vim.api.nvim_buf_get_name(buf))
	local own = vim.api.nvim_buf_call(buf, function()
		return vim.fn.swapname("%")
	end)
	local dirs = {}
	for _, dir in ipairs(vim.split(vim.o.directory, ",", { plain = true })) do
		if dir == "." then
			dir = vim.fn.fnamemodify(file, ":h")
		end
		table.insert(dirs, (dir:gsub("/+$", "")))
	end
	local found, seen = {}, {}
	for _, dir in ipairs(dirs) do
		-- swapfilelist() returns mangled paths with 'directory' repeated, so glob instead
		for _, swap in ipairs(vim.fn.glob(dir .. "/{.,}*.sw?", true, true)) do
			local fname = vim.fn.swapinfo(swap).fname
			if swap ~= own and not seen[swap] and fname and real(fname) == file then
				seen[swap] = true
				table.insert(found, swap)
			end
		end
	end
	return found
end

local function describe(swap)
	local info = vim.fn.swapinfo(swap)
	local parts = { vim.fn.fnamemodify(swap, ":t") }
	if info.mtime then
		table.insert(parts, os.date("%Y-%m-%d %H:%M", info.mtime))
	end
	table.insert(parts, info.dirty == 1 and "unsaved changes" or "no changes")
	if info.pid and info.pid > 0 and vim.uv.kill(info.pid, 0) == 0 then
		table.insert(parts, "IN USE by pid " .. info.pid)
	end
	return table.concat(parts, ", ")
end

local function recover(swap)
	local out = vim.fn.tempname()
	local res = vim.system({
		vim.v.progpath, "-es", "-u", "NONE", "-i", "NONE", "-n", "-r", swap,
		"+w! " .. vim.fn.fnameescape(out), "+qa!",
	}):wait()
	if res.code ~= 0 or vim.fn.filereadable(out) == 0 then
		vim.notify("Failed to recover " .. swap .. "\n" .. (res.stderr or ""), vim.log.levels.ERROR)
		return nil
	end
	local lines = vim.fn.readfile(out)
	vim.fn.delete(out)
	return lines
end

local function make_editable(buf)
	vim.bo[buf].readonly = false
	vim.bo[buf].modifiable = true
	vim.bo[buf].swapfile = true
end

local function delete_swap(swap)
	if vim.fn.delete(swap) ~= 0 then
		vim.notify("Could not delete " .. swap, vim.log.levels.ERROR)
		return false
	end
	return true
end

-- Ask what to do with a swap file once its diff has been closed.
-- Calls done() afterwards.
local function ask(buf, swap, done)
	if vim.fn.filereadable(swap) == 0 then
		return done()
	end
	local msg = ("Diff closed. Swap file still exists:\n%s"):format(describe(swap))
	local choice = vim.fn.confirm(msg, "&Delete swap\n&Keep swap\nKeep and &edit", 1)
	if choice == 1 then
		if delete_swap(swap) and vim.api.nvim_buf_is_valid(buf) then
			make_editable(buf)
		end
	elseif choice == 3 and vim.api.nvim_buf_is_valid(buf) then
		make_editable(buf)
	end
	done()
end

local function show_diff(buf, swap, done)
	local lines = recover(swap)
	if not lines then
		return done()
	end
	local orig_win = vim.fn.bufwinid(buf)
	if orig_win == -1 then
		vim.api.nvim_set_current_buf(buf)
		orig_win = vim.api.nvim_get_current_win()
	end
	vim.api.nvim_set_current_win(orig_win)
	local ft = vim.bo[buf].filetype
	vim.cmd("vertical new")
	local scratch = vim.api.nvim_get_current_buf()
	vim.bo[scratch].buftype = "nofile"
	vim.bo[scratch].bufhidden = "wipe"
	vim.bo[scratch].swapfile = false
	vim.api.nvim_buf_set_lines(scratch, 0, -1, false, lines)
	vim.bo[scratch].filetype = ft
	pcall(vim.api.nvim_buf_set_name, scratch, "swap://" .. vim.fn.fnamemodify(swap, ":t"))
	vim.bo[scratch].modifiable = false
	vim.cmd("diffthis")
	local scratch_win = vim.api.nvim_get_current_win()
	if M.config.close_key then
		vim.keymap.set("n", M.config.close_key, "<Cmd>close<CR>", { buffer = scratch, desc = "Close swap diff" })
	end
	vim.api.nvim_set_current_win(orig_win)
	vim.cmd("diffthis")
	vim.api.nvim_create_autocmd("WinClosed", {
		pattern = tostring(orig_win),
		once = true,
		callback = function()
			vim.schedule(function()
				if vim.api.nvim_win_is_valid(scratch_win) then
					vim.api.nvim_win_close(scratch_win, true)
				end
			end)
		end,
	})
	vim.notify("Showing swap file " .. describe(swap) .. "\nClose the diff window to delete or keep it")

	vim.api.nvim_create_autocmd("BufWinLeave", {
		buffer = scratch,
		once = true,
		callback = function()
			if vim.api.nvim_win_is_valid(orig_win) then
				vim.api.nvim_win_call(orig_win, function()
					vim.cmd("diffoff")
				end)
			end
			vim.schedule(function()
				ask(buf, swap, done)
			end)
		end,
	})
end

function M.diff(buf, swaps)
	buf = buf or vim.api.nvim_get_current_buf()
	swaps = swaps or swaps_for(buf)
	if #swaps == 0 then
		vim.notify("No swap files for " .. vim.api.nvim_buf_get_name(buf), vim.log.levels.WARN)
		return
	end
	local i = 0
	local function next_swap()
		i = i + 1
		if i <= #swaps and vim.api.nvim_buf_is_valid(buf) then
			show_diff(buf, swaps[i], next_swap)
		end
	end
	next_swap()
end

function M.delete(buf)
	buf = buf or vim.api.nvim_get_current_buf()
	local swaps = swaps_for(buf)
	if #swaps == 0 then
		vim.notify("No swap files for " .. vim.api.nvim_buf_get_name(buf))
		return
	end
	for _, swap in ipairs(swaps) do
		if delete_swap(swap) then
			vim.notify("Deleted " .. swap)
		end
	end
end

function M.setup(opts)
	M.config = vim.tbl_extend("force", M.config, opts or {})
	local group = vim.api.nvim_create_augroup("SwapHandler", { clear = true })
	if not M.config.auto then
		return
	end

	vim.api.nvim_create_autocmd("SwapExists", {
		group = group,
		callback = function(ev)
			if #vim.api.nvim_list_uis() == 0 then
				return
			end
			vim.v.swapchoice = "o"
			local key = real(vim.fn.fnamemodify(ev.file, ":p"))
			pending[key] = pending[key] or {}
			table.insert(pending[key], vim.v.swapname)
		end,
	})

	vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
		group = group,
		callback = function(ev)
			local key = real(vim.api.nvim_buf_get_name(ev.buf))
			local swaps = pending[key]
			if not swaps then
				return
			end
			pending[key] = nil
			vim.schedule(function()
				if not vim.api.nvim_buf_is_valid(ev.buf) then
					return
				end
				vim.api.nvim_set_current_buf(ev.buf)
				-- Prefer every swap file found, falling back to the one Neovim reported
				local found = swaps_for(ev.buf)
				M.diff(ev.buf, #found > 0 and found or swaps)
			end)
		end,
	})
end

return M
