-- Neovim for the Rust course. rust-analyzer runs through Neovim's own LSP client; mini.nvim adds
-- completion, a file explorer, a picker, key hints, a status line and bracket pairs. Neovim runs
-- in a terminal inside the course's page, and a browser keeps a few keys for itself (Ctrl-W,
-- Ctrl-T and Ctrl-N on Windows and Linux), so <Space>w stands in for Ctrl-W.

vim.g.mapleader = " "
vim.g.maplocalleader = " "
-- tools that `cargo install` puts here, as in the terminal's login shell
vim.env.PATH = vim.env.HOME .. "/.cargo/bin:" .. vim.env.PATH

local o = vim.o
o.number = true
o.mouse = "a"
o.termguicolors = true
o.signcolumn = "yes"
o.cursorline = true
o.laststatus = 3
o.winborder = "rounded"
o.expandtab = true
o.shiftwidth = 4
o.tabstop = 4
o.ignorecase = true
o.smartcase = true
o.splitright = true
o.splitbelow = true
o.scrolloff = 4
o.updatetime = 300
o.undofile = true
-- the files are saved for you (below), and a session can end at any time with the sandbox
o.swapfile = false
o.completeopt = "menuone,noselect,fuzzy"
o.shell = "bash"

vim.diagnostic.config({ virtual_text = true, severity_sort = true, float = { source = true } })

-- mini.nvim
-- the page's font has no Nerd Font glyphs, so icons are letters and the status line's are words
require("mini.icons").setup({ style = "ascii" })
require("mini.statusline").setup({ use_icons = false })
require("mini.completion").setup()
require("mini.pairs").setup()
require("mini.files").setup()
require("mini.pick").setup()
require("mini.extra").setup()
vim.ui.select = MiniPick.ui_select

local clue = require("mini.clue")
clue.setup({
  triggers = {
    { mode = { "n", "x" }, keys = "<Leader>" },
    { mode = "n", keys = "[" },
    { mode = "n", keys = "]" },
    { mode = "i", keys = "<C-x>" },
    { mode = { "n", "x" }, keys = "g" },
    { mode = { "n", "x" }, keys = "'" },
    { mode = { "n", "x" }, keys = "`" },
    { mode = { "n", "x" }, keys = '"' },
    { mode = { "i", "c" }, keys = "<C-r>" },
    { mode = "n", keys = "<C-w>" },
    { mode = { "n", "x" }, keys = "z" },
  },
  clues = {
    clue.gen_clues.square_brackets(),
    clue.gen_clues.builtin_completion(),
    clue.gen_clues.g(),
    clue.gen_clues.marks(),
    clue.gen_clues.registers(),
    clue.gen_clues.windows(),
    clue.gen_clues.z(),
  },
  window = { delay = 400 },
})

-- rust-analyzer, the toolchain's own. The workspace is the nearest folder with a Cargo.lock,
-- and the nearest with a Cargo.toml for a project that has not been built yet.
vim.lsp.config("*", { capabilities = MiniCompletion.get_lsp_capabilities() })
vim.lsp.config("rust_analyzer", {
  cmd = { "rust-analyzer" },
  filetypes = { "rust" },
  root_markers = { "Cargo.lock", "Cargo.toml" },
  settings = { ["rust-analyzer"] = { check = { command = "clippy" } } },
})
vim.lsp.enable("rust_analyzer")

vim.api.nvim_create_autocmd("LspAttach", {
  callback = function(ev)
    local client = vim.lsp.get_client_by_id(ev.data.client_id)
    if client and client:supports_method("textDocument/inlayHint") then vim.lsp.inlay_hint.enable(true, { bufnr = ev.buf }) end
    -- beside Neovim's own LSP keys: K, gra, gri, grn, grr, grt, gO, [d and ]d
    vim.keymap.set("n", "gd", vim.lsp.buf.definition, { buffer = ev.buf, desc = "Go to definition" })
  end,
})

-- rust-analyzer asks for new inlay hints while it is still loading the project, gets none, and
-- does not ask again once it is done: ask each time one of its jobs ends
vim.api.nvim_create_autocmd("LspProgress", {
  callback = function(ev)
    if ev.data.params.value.kind ~= "end" then return end
    vim.lsp.handlers["workspace/inlayHint/refresh"](nil, nil, { client_id = ev.data.client_id, method = "workspace/inlayHint/refresh" })
  end,
})

-- :w formats the file with rust-analyzer (rustfmt) first. The saves below do not, so the text
-- never moves under the cursor.
local autosaving = false
vim.api.nvim_create_autocmd("BufWritePre", {
  callback = function(ev)
    if autosaving or #vim.lsp.get_clients({ bufnr = ev.buf, method = "textDocument/formatting" }) == 0 then return end
    vim.lsp.buf.format({ bufnr = ev.buf, timeout_ms = 3000 })
  end,
})

-- Every changed file saves itself a second after an edit made outside insert mode, when Neovim
-- loses focus (a click elsewhere in the page: Check and Run read the files on disk), and when you
-- leave a buffer.
local function save_all()
  autosaving = true
  for _, b in ipairs(vim.api.nvim_list_bufs()) do
    local bo = vim.bo[b]
    if bo.modified and bo.buftype == "" and not bo.readonly and vim.api.nvim_buf_get_name(b) ~= "" then
      vim.api.nvim_buf_call(b, function() vim.cmd("silent! update") end)
    end
  end
  autosaving = false
end
local soon = assert(vim.uv.new_timer())
vim.api.nvim_create_autocmd({ "TextChanged", "InsertLeave" }, {
  callback = function()
    soon:stop()
    soon:start(1000, 0, vim.schedule_wrap(function()
      if not vim.fn.mode():match("^[iR]") then save_all() end
    end))
  end,
})
vim.api.nvim_create_autocmd({ "FocusLost", "BufLeave" }, { callback = save_all })

-- the explorer, on the folder Neovim started in when it got no file
vim.api.nvim_create_autocmd("VimEnter", {
  callback = function()
    if vim.fn.argc() == 0 then MiniFiles.open() end
  end,
})
vim.api.nvim_create_autocmd("User", {
  pattern = "MiniFilesBufferCreate",
  callback = function(ev)
    vim.keymap.set("n", "<CR>", function() MiniFiles.go_in({ close_on_file = true }) end, { buffer = ev.data.buf_id, desc = "Open" })
  end,
})

-- a ' starts a lifetime or a char as often as a pair, so in Rust it gets no partner
vim.api.nvim_create_autocmd("FileType", {
  pattern = "rust",
  callback = function(ev) MiniPairs.unmap_buf(ev.buf, "i", "'", "''") end,
})

-- completion: Tab and Shift-Tab move in the menu (Ctrl-N belongs to the browser), and otherwise
-- jump between the places a completed function call leaves to fill in, as Neovim's own Tab
-- does; Enter accepts
local function tab(dir, key, menu_key)
  return function()
    if vim.fn.pumvisible() == 1 then return menu_key end
    if vim.snippet.active({ direction = dir }) then return ("<Cmd>lua vim.snippet.jump(%d)<CR>"):format(dir) end
    return key
  end
end
vim.keymap.set("i", "<Tab>", tab(1, "<Tab>", "<C-n>"), { expr = true })
vim.keymap.set("i", "<S-Tab>", tab(-1, "<S-Tab>", "<C-p>"), { expr = true })
_G.cr_action = function()
  if vim.fn.complete_info()["selected"] ~= -1 then return "\25" end
  return MiniPairs.cr()
end
vim.keymap.set("i", "<CR>", "v:lua.cr_action()", { expr = true })

local leader = function(keys, rhs, desc) vim.keymap.set("n", "<Leader>" .. keys, rhs, { desc = desc }) end
leader("f", function() MiniPick.builtin.files() end, "Find a file")
leader("/", function() MiniPick.builtin.grep_live() end, "Search the text")
leader("b", function() MiniPick.builtin.buffers() end, "Open buffers")
leader("d", function() MiniExtra.pickers.diagnostic() end, "Diagnostics")
leader("s", function() MiniExtra.pickers.lsp({ scope = "document_symbol" }) end, "Symbols in this file")
leader("h", function() MiniPick.builtin.help() end, "Help")
leader("e", function()
  local file = vim.api.nvim_buf_get_name(0)
  MiniFiles.open(file ~= "" and vim.uv.fs_stat(file) and file or nil)
end, "Explorer, at this file")
vim.keymap.set("n", "<Leader>w", "<C-w>", { remap = true, desc = "Windows (Ctrl-W)" })

-- :Termdebug runs rust-gdb, which knows how to show Rust's types. The ! adds termdebug to the
-- plugins Neovim loads after this file, so it is loaded once
vim.g.termdebug_config = { command = "rust-gdb" }
vim.cmd("packadd! termdebug")
