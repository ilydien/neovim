return {
  {
    "folke/snacks.nvim",
    opts = {
      dashboard = {
        preset = {
          -- Raster /DIEN 41x6. Harus sama dengan data animasi di lua/beams/data.lua
          -- (di-bake oleh tarang). Spasi di awal baris membentuk garis diagonal.
          header = [[
    ██╗ ██████╗  ██╗  ███████╗ ███╗   ██╗
   ██╔╝ ██╔══██╗ ██║  ██╔════╝ ████╗  ██║
  ██╔╝  ██║  ██║ ██║  █████╗   ██╔██╗ ██║
 ██╔╝   ██║  ██║ ██║  ██╔══╝   ██║╚██╗██║
██╔╝    ██████╔╝ ██║  ███████╗ ██║ ╚████║
╚═╝     ╚═════╝  ╚═╝  ╚══════╝ ╚═╝  ╚═══╝
]],
        },
      },
    },
  },
}
