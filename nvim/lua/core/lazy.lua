-- core/lazy.lua
-- Bootstrap lazy.nvim (the plugin manager that replaces vim-plug) and load
-- every plugin spec under lua/plugins/.

local uv = vim.uv or vim.loop
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"

-- The commit of lazy.nvim pinned in lazy-lock.json, or nil if there is none.
local function pinned_commit()
  local file = io.open(vim.fn.stdpath("config") .. "/lazy-lock.json", "r")
  if not file then
    return nil
  end
  local text = file:read("*a")
  file:close()
  local ok, lock = pcall(vim.json.decode, text)
  local entry = ok and type(lock) == "table" and lock["lazy.nvim"]
  local commit = type(entry) == "table" and entry.commit
  if type(commit) == "string" and #commit == 40 and not commit:find("%X") then
    return commit
  end
  return nil
end

-- Variables that point git at another repository or index. "git -C" does not
-- override them, so git would modify that repository instead of lazy.nvim.
local repository_env = {
  "GIT_DIR",
  "GIT_WORK_TREE",
  "GIT_INDEX_FILE",
  "GIT_COMMON_DIR",
  "GIT_OBJECT_DIRECTORY",
  "GIT_ALTERNATE_OBJECT_DIRECTORIES",
}

-- Run git without the variables above, and put them back even if it fails.
-- The rest of the user's git configuration stays in effect.
local function git(...)
  local saved = {}
  for _, name in ipairs(repository_env) do
    saved[name] = vim.env[name]
    vim.env[name] = nil
  end
  local ok, out = pcall(vim.fn.system, { "git", ... })
  ok = ok and vim.v.shell_error == 0
  for name, value in pairs(saved) do
    vim.env[name] = value
  end
  return ok, out
end

-- Fetch the pinned commit, or the stable release if nothing is pinned. lazy.nvim
-- rewrites lazy-lock.json with the versions it finds, so any other version would
-- modify the tracked file on the first start of a new machine.
-- Everything happens in a new temporary directory, which is moved into place only
-- when it is complete: a failure never leaves a wrong version for the next start.
local function bootstrap()
  local repo = "https://github.com/folke/lazy.nvim.git"
  local parent = vim.fn.fnamemodify(lazypath, ":h")
  local made, err = pcall(vim.fn.mkdir, parent, "p")
  if not made then
    return false, err
  end
  local tmp, reason = uv.fs_mkdtemp(parent .. "/.bootstrap-XXXXXX")
  if not tmp then
    return false, reason
  end

  local dir = tmp .. "/lazy.nvim"
  local commit = pinned_commit()
  local ok, out
  if commit then
    ok, out = git("clone", "--filter=blob:none", "--no-checkout", repo, dir)
    if ok then
      ok, out = git("-C", dir, "checkout", "--detach", commit)
    end
  else
    ok, out = git("clone", "--filter=blob:none", "--branch=stable", repo, dir)
  end
  if ok then
    ok, out = uv.fs_rename(dir, lazypath)
  end
  vim.fn.delete(tmp, "rf")
  return ok, out
end

if not uv.fs_stat(lazypath) then
  local ok, out = bootstrap()
  if not ok then
    vim.api.nvim_echo({
      { "Failed to clone lazy.nvim:\n", "ErrorMsg" },
      { tostring(out), "WarningMsg" },
      { "\nPress any key to exit...", "MoreMsg" },
    }, true, {})
    vim.fn.getchar()
    os.exit(1)
  end
end
vim.opt.rtp:prepend(lazypath)

require("lazy").setup({
  spec = {
    { import = "plugins" },
  },
  install = { colorscheme = { "catppuccin-mocha" } },
  checker = { enabled = false }, -- old config kept check_plug_update = false
  change_detection = { notify = false },
})
