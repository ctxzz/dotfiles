-- plugins/lsp.lua
-- Language servers + completion, using Neovim's built-in LSP client
-- (`vim.lsp.config` / `vim.lsp.enable`, Neovim 0.11+).
--
--   neovim/nvim-lspconfig          -> server definitions (cmd / filetypes / root markers)
--   mason-org/mason.nvim           -> installs the server binaries (:Mason)
--   mason-org/mason-lspconfig.nvim -> installs `ensure_installed` and calls
--                                     vim.lsp.enable() for every installed server
--   saghen/blink.cmp               -> completion menu (LSP, buffer, path, snippets)
--   folke/lazydev.nvim             -> makes lua_ls understand the Neovim API in this config
--
-- Key mappings are Neovim's defaults: K (hover), grn (rename), gra (code
-- action), grr (references), gri (implementation), gO (document symbols),
-- [d / ]d (diagnostics), <C-]> (definition), plus `gd` added below.

return {
  { "mason-org/mason.nvim", cmd = "Mason", opts = {} },

  {
    "mason-org/mason-lspconfig.nvim",
    event = { "BufReadPre", "BufNewFile" },
    dependencies = { "mason-org/mason.nvim", "neovim/nvim-lspconfig" },
    opts = {
      -- lua_ls is a standalone binary; the others need node (npm) or go,
      -- which mise provides (.config/mise/config.toml).
      ensure_installed = { "lua_ls", "bashls", "pyright", "ts_ls", "gopls" },
    },
    config = function(_, opts)
      vim.diagnostic.config({
        virtual_text = true, -- off by default since Neovim 0.11
        severity_sort = true,
      })

      vim.api.nvim_create_autocmd("LspAttach", {
        group = vim.api.nvim_create_augroup("dotfiles_lsp", { clear = true }),
        callback = function(ev)
          vim.keymap.set("n", "gd", vim.lsp.buf.definition, { buffer = ev.buf, desc = "Go to definition" })
        end,
      })

      require("mason-lspconfig").setup(opts)
    end,
  },

  {
    "saghen/blink.cmp",
    version = "1.*", -- release tags ship a prebuilt fuzzy matcher (no Rust toolchain needed)
    event = { "InsertEnter", "CmdlineEnter" },
    opts = {
      -- <C-y> accept, <C-n>/<C-p> select, <C-space> open menu / docs, <C-e> close
      keymap = { preset = "default" },
      completion = { documentation = { auto_show = true } },
      signature = { enabled = true },
      sources = {
        default = { "lazydev", "lsp", "path", "snippets", "buffer" },
        providers = {
          lazydev = { name = "LazyDev", module = "lazydev.integrations.blink", score_offset = 100 },
        },
      },
    },
  },

  { "folke/lazydev.nvim", ft = "lua", opts = {} },
}
