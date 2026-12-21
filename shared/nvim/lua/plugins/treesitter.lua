-- nvim-treesitter's `main` branch. `master` is archived and its query
-- directives predate Neovim 0.12's match format, so on 0.13 they crash the
-- highlighter ("attempt to call method 'range'"), e.g. on bash heredocs.
--
-- main only installs parsers and queries; highlighting is Neovim's own,
-- started per buffer below. Parsers build with the tree-sitter CLI
-- (home/dev/neovim.nix).
local ensure_installed = {
  'astro', 'bash', 'css', 'dockerfile', 'go', 'html', 'javascript', 'make',
  'markdown', 'markdown_inline', 'nix', 'php', 'rust', 'sql', 'templ', 'toml',
  'tsx', 'typescript', 'yaml',
}

return {
  "nvim-treesitter/nvim-treesitter",
  branch = "main",
  lazy = false,
  build = ":TSUpdate",
  config = function()
    local ts = require("nvim-treesitter")
    ts.install(ensure_installed)

    local available = {}
    for _, lang in ipairs(ts.get_available()) do available[lang] = true end

    vim.api.nvim_create_autocmd("FileType", {
      group = vim.api.nvim_create_augroup("treesitter-start", { clear = true }),
      callback = function(args)
        local lang = vim.treesitter.language.get_lang(args.match)
        if not lang then return end
        if pcall(vim.treesitter.start, args.buf, lang) then return end
        -- auto_install: fetch a known parser on first use, then start it.
        if available[lang] then
          ts.install(lang):await(function()
            if vim.api.nvim_buf_is_valid(args.buf) then pcall(vim.treesitter.start, args.buf, lang) end
          end)
        end
      end,
    })
  end,
}
