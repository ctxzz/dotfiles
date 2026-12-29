-- Neovim の設定が読み込まれ、エラーが出ていないことを確かめる。run.sh の段階 10 が、
-- 設定を読み込む前（--cmd）に実行する。設計: docs/design/03c-integration-tests.md 3.8 節
--
-- すべて満たされた場合だけ、最後に vim.g.integration_result のファイルを作る。
-- 満たされなければ、内容を標準エラーに出し、終了コード 1 で終わる。

-- 起動が終わってから判定するまでの時間（ミリ秒）。lazy.nvim は、プラグインの設定の関数で起きた
-- エラーを受け止め、vim.schedule で後から通知する。予約された処理を、先に終わらせるために待つ
local SETTLE_MS = 3000

local MODULES = { "core.options", "core.keymaps", "core.autocmds", "core.lazy", "lazy" }

-- エラーとみなすメッセージ。Error という文字列を含むだけの行は、エラーとみなさない
local PATTERNS = {
  "^E%d+:",
  "Error detected while processing", -- Neovim 0.11 まで
  "Error executing lua",
  "^Error in .+:$", -- 0.12 から、上の 2 つは次の形に変わった
  "^Lua callback:",
  "^Lua :command callback:",
  "^vim%.schedule callback:",
  "Failed to run", -- lazy.nvim
}

-- ERROR の水準の通知を、設定を読み込む前から記録する
local notified = {}
local original_notify = vim.notify
local function monitor(message, level, options)
  if type(level) == "number" and level >= vim.log.levels.ERROR then
    notified[#notified + 1] = tostring(message)
  end
  return original_notify(message, level, options)
end
vim.notify = monitor

local function is_error(line)
  for _, pattern in ipairs(PATTERNS) do
    if line:find(pattern) then
      return true
    end
  end
  return false
end

local function find_problems()
  local problems = {}
  local function add(problem)
    problems[#problems + 1] = problem
  end

  if vim.g.mapleader ~= " " then
    add("mapleader が空白 1 文字ではありません（init.lua が読み込まれていません）")
  end
  for _, name in ipairs(MODULES) do
    if package.loaded[name] == nil then
      add("モジュールが読み込まれていません: " .. name)
    end
  end
  if vim.v.errmsg ~= "" then
    add("エラーが起きています（v:errmsg）: " .. vim.v.errmsg)
  end
  -- 置き換えられたあとの通知は記録できない。見逃したまま成功にしない
  if vim.notify ~= monitor then
    add("vim.notify が置き換えられたため、エラーの通知を監視できません")
  end
  for _, message in ipairs(notified) do
    add("エラーの通知があります: " .. message)
  end
  local messages = vim.api.nvim_exec2("messages", { output = true }).output
  for line in vim.gsplit(messages, "\n", { plain = true }) do
    if is_error(line) then
      add("メッセージにエラーがあります: " .. line)
    end
  end
  return problems
end

local function finish()
  local ok, problems = pcall(find_problems)
  if not ok then
    problems = { "確認の処理が失敗しました: " .. tostring(problems) }
  end
  if #problems == 0 then
    local file, reason = io.open(vim.g.integration_result, "w")
    if file then
      file:write("ok\n")
      file:close()
      vim.cmd("qall!")
      return
    end
    problems = { "結果のファイルを作れません: " .. tostring(reason) }
  end
  io.stderr:write("\n")
  for _, problem in ipairs(problems) do
    io.stderr:write(problem, "\n")
  end
  vim.cmd("cquit 1")
end

vim.api.nvim_create_autocmd("VimEnter", {
  once = true,
  callback = function()
    vim.defer_fn(finish, SETTLE_MS)
  end,
})
