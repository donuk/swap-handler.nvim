local M = {}

function M.real(path)
	return vim.uv.fs_realpath(path) or path
end

local function swap_directories(file)
	return vim.iter(vim.split(vim.o.directory, ",", { plain = true }))
		:map(function(dir)
			dir = dir == "." and vim.fs.dirname(file) or dir
			return (dir:gsub("/+$", ""))
		end)
		:totable()
end

-- Globs rather than using swapfilelist(), which returns mangled paths when
-- 'directory' ends in "//".
function M.find(buf)
	local file = M.real(vim.api.nvim_buf_get_name(buf))
	local own = M.real(vim.api.nvim_buf_call(buf, function()
		return vim.fn.swapname("%")
	end))
	local found = {}
	for _, dir in ipairs(swap_directories(file)) do
		-- "{.,}*" doesn't match dotfiles, so glob each pattern separately.
		for _, pattern in ipairs({ "/*.sw?", "/.*.sw?" }) do
			for _, path in ipairs(vim.fn.glob(dir .. pattern, true, true)) do
				local fname = vim.fn.swapinfo(path).fname
				if M.real(path) ~= own and fname and M.real(fname) == file then
					table.insert(found, path)
				end
			end
		end
	end
	return found
end

function M.describe(path)
	local info = vim.fn.swapinfo(path)
	local parts = {
		vim.fs.basename(path),
		os.date("%Y-%m-%d %H:%M", info.mtime),
		info.dirty == 1 and "unsaved changes" or "no changes",
	}
	if info.pid and info.pid > 0 and vim.uv.kill(info.pid, 0) == 0 then
		table.insert(parts, "IN USE by pid " .. info.pid)
	end
	return table.concat(parts, ", ")
end

-- Recovers in a separate Neovim so the current session is untouched.
function M.recover(path)
	local out = vim.fn.tempname()
	local res = vim.system({
		vim.v.progpath, "-es", "-u", "NONE", "-i", "NONE", "-n", "-r", path,
		"+w! " .. vim.fn.fnameescape(out), "+qa!",
	}):wait()
	if res.code ~= 0 or vim.fn.filereadable(out) == 0 then
		vim.notify("Failed to recover " .. path .. "\n" .. (res.stderr or ""), vim.log.levels.ERROR)
		return nil
	end
	local lines = vim.fn.readfile(out)
	vim.fn.delete(out)
	return lines
end

function M.delete(path)
	if vim.fn.delete(path) ~= 0 then
		vim.notify("Could not delete " .. path, vim.log.levels.ERROR)
		return false
	end
	return true
end

return M
