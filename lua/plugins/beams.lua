return {
  {
    "folke/snacks.nvim",
    optional = true,
    init = function()
      require("beams").setup()
    end,
  },
}
