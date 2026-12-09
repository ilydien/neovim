return {
  "nvim-lualine/lualine.nvim",
  opts = function(_, opts)
    -- Section default lualine (seperti tampilan standar)
    opts.sections = {
      -- Blok pertama: sisi kiri rata (persegi), sisi kanan miring.
      -- Separator kanan otomatis memakai section_separators.left.
      lualine_a = { "mode" },
      lualine_b = { "branch", "diff", "diagnostics" },
      lualine_c = { "filename" },
      lualine_x = { "encoding", "fileformat", "filetype" },
      -- lualine_y = { "progress" },
      lualine_z = { "location" },
    }

    -- Buang extension "neo-tree" supaya panel tree ikut menampilkan lualine penuh.
    -- LazyVim default: { "neo-tree", "lazy", "fzf" }
    opts.extensions = { "lazy" }

    -- Separator miring (slant), bukan rounded.
    -- left dipakai di ujung kanan blok, right di awal blok kanan.
    opts.options = vim.tbl_deep_extend("force", opts.options or {}, {
      section_separators = { left = "", right = "" },
      component_separators = { left = "/", right = "/" },
    })

    -- Tengah statusline transparan: section c (nama file) ikut tembus,
    -- bukan hanya area kosongnya. Warna pill a/b tetap dipertahankan.
    opts.options.theme = function()
      local theme = require("lualine.utils.loader").load_theme("auto")
      for _, mode in pairs(theme) do
        if type(mode) == "table" and type(mode.c) == "table" then
          mode.c.bg = "none"
        end
      end
      return theme
    end
  end,
}
