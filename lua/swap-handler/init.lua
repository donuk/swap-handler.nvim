local swap = require("swap-handler.swap")

local M = {}

M.config = {
	auto = true,
	close_key = "q",
}

local pending = {}
local diff_wins = {}
local aborted = {}

local function find_swaps(buf)
	local paths = swap.find(buf)
	if #paths == 0 then
		vim.notify("No swap files for " .. vim.api.nvim_buf_get_name(buf), vim.log.levels.WARN)
	end
	return paths
end

local function make_editable(buf)
	vim.bo[buf].readonly = false
	vim.bo[buf].modifiable = true
	-- Toggling makes Vim recreate the swap file under its canonical name
	-- rather than keeping the ".swo" it picked while the old one existed.
	vim.bo[buf].swapfile = false
	vim.bo[buf].swapfile = true
end

local function ask_delete(buf, path)
	if vim.fn.filereadable(path) == 0 then
		return
	end
	local msg = "Diff closed. Swap file still exists:\n" .. swap.describe(path)
	local choice = vim.fn.confirm(msg, "&Delete swap\n&Keep swap\nKeep and &edit", 1)
	local editable = choice == 3 or (choice == 1 and swap.delete(path))
	if editable and vim.api.nvim_buf_is_valid(buf) then
		make_editable(buf)
	end
end

local function open_scratch(lines, name, filetype)
	vim.cmd.vnew()
	local buf = vim.api.nvim_get_current_buf()
	vim.bo[buf].buftype = "nofile"
	vim.bo[buf].bufhidden = "wipe"
	vim.bo[buf].swapfile = false
	vim.bo[buf].filetype = filetype
	vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
	vim.bo[buf].modifiable = false
	pcall(vim.api.nvim_buf_set_name, buf, name)
	return buf, vim.api.nvim_get_current_win()
end

local function show_diff(buf, path, lines, on_close)
	vim.api.nvim_set_current_buf(buf)
	local win = vim.api.nvim_get_current_win()
	local scratch, scratch_win = open_scratch(lines, "swap://" .. vim.fs.basename(path), vim.bo[buf].filetype)
	diff_wins[buf] = scratch_win
	vim.cmd.diffthis()
	vim.api.nvim_set_current_win(win)
	vim.cmd.diffthis()

	if M.config.close_key then
		vim.keymap.set("n", M.config.close_key, vim.cmd.close, { buffer = scratch, desc = "Close swap diff" })
	end

	vim.api.nvim_create_autocmd("WinClosed", {
		pattern = tostring(win),
		once = true,
		callback = function()
			vim.schedule(function()
				pcall(vim.api.nvim_win_close, scratch_win, true)
			end)
		end,
	})

	vim.api.nvim_create_autocmd("BufWinLeave", {
		buffer = scratch,
		once = true,
		callback = function()
			diff_wins[buf] = nil
			if vim.api.nvim_win_is_valid(win) then
				vim.api.nvim_win_call(win, vim.cmd.diffoff)
			end
			vim.schedule(on_close)
		end,
	})

	vim.notify("Showing " .. swap.describe(path) .. "\nClose the diff window to delete or keep the swap file")
end

function M.diff(buf)
	buf = buf or vim.api.nvim_get_current_buf()
	local paths = find_swaps(buf)

	local function review(i)
		local path = paths[i]
		if not path or not vim.api.nvim_buf_is_valid(buf) then
			return
		end
		local lines = swap.recover(path)
		if not lines then
			return review(i + 1)
		end
		show_diff(buf, path, lines, function()
			if aborted[buf] then
				aborted[buf] = nil
				return
			end
			ask_delete(buf, path)
			review(i + 1)
		end)
	end

	review(1)
end

function M.delete(buf)
	buf = buf or vim.api.nvim_get_current_buf()
	local ok = true
	for _, path in ipairs(find_swaps(buf)) do
		if swap.delete(path) then
			vim.notify("Deleted " .. path)
		else
			ok = false
		end
	end

	local diff_win = diff_wins[buf]
	if diff_win and vim.api.nvim_win_is_valid(diff_win) then
		aborted[buf] = true
		vim.api.nvim_win_close(diff_win, true)
	end
	if ok then
		make_editable(buf)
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
			pending[swap.real(vim.fn.fnamemodify(ev.file, ":p"))] = true
		end,
	})

	vim.api.nvim_create_autocmd({ "BufReadPost", "BufNewFile" }, {
		group = group,
		callback = function(ev)
			local key = swap.real(vim.api.nvim_buf_get_name(ev.buf))
			if not pending[key] then
				return
			end
			pending[key] = nil
			vim.schedule(function()
				if vim.api.nvim_buf_is_valid(ev.buf) then
					M.diff(ev.buf)
				end
			end)
		end,
	})
end

return M
