-- plugins/treesitter.lua
-- Replaces sheerun/vim-polyglot with nvim-treesitter.
--
-- This uses nvim-treesitter's `main` branch (the old `master` branch with
-- `require('nvim-treesitter.configs').setup` is frozen). On `main` the plugin
-- only installs parsers + queries; highlighting itself is Neovim core's
-- `vim.treesitter.start()`, which we call from a FileType autocmd below.
--
-- Requirements (see README): Neovim 0.12+, the `tree-sitter` CLI, a C
-- compiler, `tar` and `curl`.
--
-- NOTE: the old Vim config disabled polyglot's indent detection so it wouldn't
-- override the 2-space defaults. Treesitter indent is not enabled here either,
-- so the filetype indents in core/autocmds.lua remain authoritative.

-- Parsers installed up front. Anything else is installed on first use
-- (the old `auto_install = true` behaviour).
local ensure_installed = {
  "lua", "vim", "vimdoc", "bash",
  "python", "javascript", "typescript", "tsx",
  "go", "rust", "json", "yaml", "toml",
  "html", "css",
}

-- Markdown is highlighted by vim-markdown (the Vim-era look), not treesitter,
-- so never install or start the markdown parsers here. Neovim core also
-- auto-starts treesitter for markdown via its ftplugin; that is turned off in
-- after/ftplugin/markdown.lua.
local ignore = { markdown = true, markdown_inline = true }

return {
  {
    "nvim-treesitter/nvim-treesitter",
    branch = "main",
    lazy = false, -- the main branch does not support lazy-loading
    build = ":TSUpdate",
    config = function()
      local ts = require("nvim-treesitter")
      ts.install(ensure_installed)

      local available = {}
      for _, lang in ipairs(ts.get_available()) do
        available[lang] = true
      end

      vim.api.nvim_create_autocmd("FileType", {
        group = vim.api.nvim_create_augroup("dotfiles_treesitter", { clear = true }),
        callback = function(ev)
          local lang = vim.treesitter.language.get_lang(ev.match)
          if not lang or ignore[lang] then
            return
          end
          -- Succeeds when a parser is already available (installed here or
          -- bundled with Neovim).
          if pcall(vim.treesitter.start, ev.buf, lang) then
            return
          end
          -- Otherwise install it on first use, then start highlighting.
          if available[lang] then
            ts.install({ lang }):await(function(err)
              if err then
                return
              end
              vim.schedule(function()
                if vim.api.nvim_buf_is_valid(ev.buf) then
                  pcall(vim.treesitter.start, ev.buf, lang)
                end
              end)
            end)
          end
        end,
      })
    end,
  },
}
