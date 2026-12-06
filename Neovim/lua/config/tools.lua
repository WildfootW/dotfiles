-- What gets installed on demand. One list, used by the plugin specs
-- (plugins/treesitter.lua, plugins/lsp.lua) and by the headless bootstrap
-- (config/bootstrap.lua) that the dotfiles installer runs.
return {
  -- nvim-treesitter parsers
  parsers = {
    "lua", "vim", "vimdoc", "bash",
    "python", "c", "cpp", "rust", "go",
    "javascript", "typescript", "html", "css", "json", "yaml",
    "markdown", "markdown_inline",
  },
  -- LSP servers, by their lspconfig names; mason installs them.
  -- pyright + bashls are Node-based (Node comes from fnm); lua_ls / clangd are
  -- standalone binaries.
  lsp_servers = { "lua_ls", "clangd", "pyright", "bashls" },
}
