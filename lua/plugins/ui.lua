return {
  {
    "LazyVim/LazyVim",
    opts = function(_, opts)
      vim.api.nvim_set_hl(0, "VertSplit", { fg = "NONE", bg = "NONE" })
      vim.api.nvim_set_hl(0, "WinSeparator", { fg = "NONE", bg = "NONE" })

      vim.opt.fillchars:append({
        vert = " ",
        eob = " ",
      })

      vim.opt.signcolumn = "yes"
    end,
  },
}
