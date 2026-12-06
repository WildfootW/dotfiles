-- Headless first-run bootstrap, run by `setup_neovim` in Misc/lib.sh:
--
--   nvim --headless "+lua require('config.bootstrap').run()" +qa
--
-- Normally treesitter parsers and mason LSP servers install in the background
-- the first time Neovim is opened. This does the same work up front and blocks
-- until it is finished, so a freshly set-up machine has nothing left to
-- download. Safe to re-run: anything already installed is skipped.
local M = {}

local function say(msg)
  io.stdout:write("[bootstrap] " .. msg .. "\n")
end

function M.run()
  local tools = require("config.tools")
  local failed = false

  local function step(name, fn)
    local ok, err = pcall(fn)
    if ok then
      say(name .. ": ok")
    else
      failed = true
      say(name .. ": FAILED — " .. tostring(err))
    end
  end

  step("treesitter parsers", function()
    -- install() returns a task; wait() blocks on it. A second install() of a
    -- language that is already being installed just waits for the first one,
    -- so this does not race the call in plugins/treesitter.lua.
    local ok = require("nvim-treesitter").install(tools.parsers):wait(600000)
    if ok == false then
      error("one or more parsers did not install")
    end
  end)

  step("LSP servers (mason)", function()
    -- Load mason only. Loading nvim-lspconfig would start mason-lspconfig's
    -- own background installs, and :MasonInstall does not wait for packages
    -- that somebody else is already installing.
    require("lazy").load({ plugins = { "mason.nvim", "mason-lspconfig.nvim" } })
    local registry = require("mason-registry")
    registry.refresh() -- synchronous when called without a callback

    local to_package = require("mason-lspconfig").get_mappings().lspconfig_to_package
    local wanted, missing = {}, {}
    for _, server in ipairs(tools.lsp_servers) do
      local pkg = to_package[server]
      if not pkg then
        error("no mason package known for LSP server '" .. server .. "'")
      end
      wanted[#wanted + 1] = pkg
      if not registry.is_installed(pkg) then
        missing[#missing + 1] = pkg
      end
    end

    if #missing > 0 then
      say("installing: " .. table.concat(missing, ", "))
      -- In headless mode :MasonInstall blocks until every package is done.
      vim.cmd("MasonInstall " .. table.concat(missing, " "))
    end

    local still_missing = {}
    for _, pkg in ipairs(wanted) do
      if not registry.is_installed(pkg) then
        still_missing[#still_missing + 1] = pkg
      end
    end
    if #still_missing > 0 then
      error("not installed: " .. table.concat(still_missing, ", "))
    end
  end)

  if failed then
    vim.cmd("cquit 1")
  end
end

return M
