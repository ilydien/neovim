-- Autocmds are automatically loaded on the VeryLazy event
-- Default autocmds that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/autocmds.lua
--
-- Add any additional autocmds here
-- with `vim.api.nvim_create_autocmd`
--
-- Or remove existing autocmds by their group name (which is prefixed with `lazyvim_` for the defaults)
-- e.g. vim.api.nvim_del_augroup_by_name("lazyvim_wrap_spell")

-- Highlight kustom yang dipertahankan setiap colorscheme berubah
local function transparent_bg(group)
  local hl = vim.api.nvim_get_hl(0, { name = group, link = false })
  hl.bg = nil
  vim.api.nvim_set_hl(0, group, hl)
end

local function user_highlights()
  -- Float Snacks (lazygit, picker, notifier) transparan
  vim.api.nvim_set_hl(0, "SnacksNormal", { bg = "none" })

  -- Aksen neo-tree
  vim.api.nvim_set_hl(0, "NeoTreeRootName", { fg = "#7aa2f7", bold = true })
  vim.api.nvim_set_hl(0, "NeoTreeDirectoryName", { fg = "#7dcfff" })
  vim.api.nvim_set_hl(0, "NeoTreeIndentMarker", { fg = "#3b4261" })

  -- Background neo-tree transparan (fg/tema asli tetap dipertahankan)
  for _, group in ipairs({
    "NeoTreeNormal",
    "NeoTreeNormalNC",
  }) do
    transparent_bg(group)
  end

  -- Garis pemisah tree tidak terlihat
  vim.api.nvim_set_hl(0, "NeoTreeWinSeparator", { fg = "none", bg = "none" })

  -- Statusline transparan: area kosong di tengah bar tidak berwarna.
  -- Dijadwalkan agar berjalan setelah tema/lualine men-set highlight-nya.
  vim.schedule(function()
    transparent_bg("StatusLine")
    transparent_bg("StatusLineNC")
  end)
end

vim.api.nvim_create_autocmd("ColorScheme", {
  group = vim.api.nvim_create_augroup("user_highlights", { clear = true }),
  callback = user_highlights,
})

-- neo-tree mendefinisikan highlight-nya saat plugin dimuat,
-- jadi terapkan ulang saat buffer neo-tree pertama kali dibuka.
vim.api.nvim_create_autocmd("FileType", {
  pattern = "neo-tree",
  callback = user_highlights,
})

user_highlights()
