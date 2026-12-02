# swap-handler.nvim

Handle Neovim swap files without leaving the editor. When you open a file
that has a swap file, the file opens read-only with the recovered swap
contents in a diff split next to it. Closing the diff asks whether to delete
or keep the swap file.

## Requirements

Neovim 0.10+ (developed on 0.12).

## Installation

With `vim.pack`:

```lua
vim.pack.add({ "https://github.com/donuk/swap-handler.nvim" })
require("swap-handler").setup()
```

## Behaviour

- On open, `SwapExists` is answered with "open read-only" and the diff opens
  automatically. Nothing happens in headless mode.
- Close the diff with `q` in the swap window, or `:close` / `:q` in either
  window. If the swap file still exists you are asked to:
  - **Delete swap**: delete it and make the buffer editable.
  - **Keep swap**: leave it, buffer stays read-only.
  - **Keep and edit**: leave it, make the buffer editable.
- The prompt shows the swap's date, whether it has unsaved changes, and
  whether another process is using it.
- If a file has several swap files, each is shown in turn.

## Commands

Available without calling `setup()`:

| Command       | Description                                         |
| ------------- | --------------------------------------------------- |
| `:SwapDiff`   | Diff the current buffer's swap files                |
| `:SwapDelete` | Delete the current buffer's swap files, close any open diff and make the buffer editable |

The buffer's own live swap file is never deleted.

## Configuration

```lua
require("swap-handler").setup({
  auto = true,     -- intercept swap file warnings and open the diff
  close_key = "q", -- key that closes the swap diff window; false to disable
})
```

Set `auto = false` to only use `:SwapDiff` / `:SwapDelete` manually.

## How it works

The swap file is recovered in a separate `nvim -es -r <swap>` process, so your
session is not affected. Swap files are found by globbing the directories in
`'directory'`, because `swapfilelist()` returns mangled paths when the
directory ends in `//`.
