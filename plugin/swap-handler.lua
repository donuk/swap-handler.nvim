if vim.g.loaded_swap_handler then
	return
end
vim.g.loaded_swap_handler = true

vim.api.nvim_create_user_command("SwapDiff", function()
	require("swap-handler").diff()
end, { desc = "Diff the swap files for the current buffer" })

vim.api.nvim_create_user_command("SwapDelete", function()
	require("swap-handler").delete()
end, { desc = "Delete swap files for the current buffer" })
