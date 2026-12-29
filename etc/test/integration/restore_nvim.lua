-- lazy-lock.json の版のプラグインを取得し、取得が最後まで行われたことを確かめる。run.sh の段階 9 が、
-- 設定を読み込んだあと（-c）に実行する。設計: docs/design/03c-integration-tests.md 3.8 節
--
-- 「+Lazy! restore」と「+qa」だけでは、Lazy コマンドが無くても終了コード 0 になる。
-- すべて成功した場合だけ、最後に vim.g.integration_result のファイルを作る。
-- 失敗したら、内容を標準エラーに出し、終了コード 1 で終わる。

-- 取得の処理が失敗したプラグインの名前
local function failed_plugins()
  local plugin_state = require("lazy.core.plugin")
  local names = {}
  for name, plugin in pairs(require("lazy.core.config").plugins) do
    if plugin_state.has_errors(plugin) then
      names[#names + 1] = name
    end
  end
  table.sort(names)
  return names
end

local function restore()
  -- ! を付けると、すべての処理が終わるまで待つ
  vim.cmd("Lazy! restore")
  local names = failed_plugins()
  if #names > 0 then
    error("取得の処理が失敗したプラグインがあります: " .. table.concat(names, ", "), 0)
  end
  local file = assert(io.open(vim.g.integration_result, "w"))
  file:write("ok\n")
  file:close()
end

local ok, reason = pcall(restore)
if ok then
  vim.cmd("qall")
else
  io.stderr:write("\nLazy! restore が失敗しました: ", tostring(reason), "\n")
  vim.cmd("cquit 1")
end
