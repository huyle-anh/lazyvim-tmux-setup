-- Keep editor keys inside the terminal rather than changing the outer mode.
return {
  {
    "folke/snacks.nvim",
    opts = {
      terminal = {
        win = {
          keys = {
            term_normal = false,
          },
        },
      },
    },
  },
}
