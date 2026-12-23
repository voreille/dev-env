local map = vim.keymap.set

map("n", "<Esc>", "<cmd>nohlsearch<CR>")
map("n", "<leader>w", "<cmd>write<CR>", { desc = "Write" })
map("n", "<leader>q", "<cmd>quit<CR>", { desc = "Quit" })

-- Edit dev-env configuration. ~/.config/dev-env/bashrc is a symlink back to
-- this repository, so edits remain version controlled.
map("n", "<leader>cb", function()
	vim.cmd.edit(vim.fn.expand("~/.config/dev-env/bashrc"))
end, { desc = "Config: bash" })

-- Window movement.
map("n", "<C-h>", "<C-w>h", { desc = "Window left" })
map("n", "<C-j>", "<C-w>j", { desc = "Window down" })
map("n", "<C-k>", "<C-w>k", { desc = "Window up" })
map("n", "<C-l>", "<C-w>l", { desc = "Window right" })

-- Keep selected text selected while indenting.
map("v", "<", "<gv")
map("v", ">", ">gv")

-- Diagnostics. Keep Vim-style mappings, but provide QWERTZ-friendly leader
-- alternatives because [ and ] are awkward on many Swiss keyboards.
map("n", "[d", function()
	vim.diagnostic.jump({ count = -1, float = true })
end, { desc = "Previous diagnostic" })
map("n", "]d", function()
	vim.diagnostic.jump({ count = 1, float = true })
end, { desc = "Next diagnostic" })
map("n", "<leader>dp", function()
	vim.diagnostic.jump({ count = -1, float = true })
end, { desc = "Diagnostic: previous" })
map("n", "<leader>dn", function()
	vim.diagnostic.jump({ count = 1, float = true })
end, { desc = "Diagnostic: next" })
map("n", "<leader>de", vim.diagnostic.open_float, { desc = "Diagnostic: details" })

-- Backtick text objects. ` is a dead key on Swiss French QWERTZ, so ci` needs
-- Shift+^ then Space; ciq / daq / viq do the same with one key.
map({ "o", "x" }, "iq", "i`", { desc = "Inside backticks" })
map({ "o", "x" }, "aq", "a`", { desc = "Around backticks" })

-- buffer movement
map("n", "<leader><leader>", "<C-^>", { desc = "Previous buffer" })

-- Terminal buffers: double Esc leaves terminal mode (a single Esc still reaches fzf,
-- Claude Code, etc.), then <C-h/j/k/l> and the rest work as in any buffer.
map("t", "<Esc><Esc>", "<C-\\><C-n>", { desc = "Exit terminal mode" })

-- send buffer to tmux
local function send_buffer_to_tmux()
	if not vim.env.TMUX then
		vim.notify("Neovim is not running inside tmux", vim.log.levels.ERROR)
		return
	end

	local target = vim.fn.input("Tmux target: ", ":2")
	if target == "" then
		return
	end

	local command = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")

	local loaded = vim.system({ "tmux", "load-buffer", "-" }, { stdin = command }):wait()

	if loaded.code ~= 0 then
		vim.notify(loaded.stderr, vim.log.levels.ERROR)
		return
	end

	local pasted = vim.system({
		"tmux",
		"paste-buffer",
		"-d",
		"-t",
		target,
	}):wait()

	if pasted.code ~= 0 then
		vim.notify(pasted.stderr, vim.log.levels.ERROR)
		return
	end

	vim.system({
		"tmux",
		"send-keys",
		"-t",
		target,
		"Enter",
	})
end

map("n", "<leader>tx", send_buffer_to_tmux, {
	desc = "Tmux: execute buffer",
})

-- general quit
map("n", "<leader>Q", "<cmd>confirm qall<CR>", {
	desc = "Quit all with confirmation",
})

-- toggle tick todo in md
vim.api.nvim_create_autocmd("FileType", {
	pattern = "markdown",
	callback = function(args)
		vim.keymap.set("n", "<localleader>x", function()
			local line = vim.api.nvim_get_current_line()

			if line:match("%- %[ %]") then
				line = line:gsub("%- %[ %]", "- [x]", 1)
			elseif line:match("%- %[x%]") then
				line = line:gsub("%- %[x%]", "- [ ]", 1)
			end

			vim.api.nvim_set_current_line(line)
		end, {
			buffer = args.buf,
			desc = "Toggle Markdown checkbox",
		})
	end,
})

-- Tabs (a tab = a window layout, e.g. diffview or debugging; files go in buffers)
map("n", "<leader>tn", "<cmd>tabnew<CR>", { desc = "Tab: new" })
map("n", "<leader>tq", "<cmd>tabclose<CR>", { desc = "Tab: close" })
map("n", "<leader>to", "<cmd>tabonly<CR>", { desc = "Tab: close others" })
map("n", "<leader>tl", "<cmd>tabs<CR>", { desc = "Tab: list" })

-- Copy the dotted name under the cursor with its import alias expanded, to paste into a
-- browser search: F.pad -> torch.nn.functional.pad (import torch.nn.functional as F).
-- Python only for the expansion; elsewhere the name is copied as is.
local function full_name_under_cursor()
	local line = vim.api.nvim_get_current_line()
	local col = vim.api.nvim_win_get_cursor(0)[2] + 1
	-- Back over the whole dotted chain, forward only to the end of the current part.
	local s, e = col, col
	while s > 1 and line:sub(s - 1, s - 1):match("[%w_.]") do
		s = s - 1
	end
	while e <= #line and line:sub(e, e):match("[%w_]") do
		e = e + 1
	end
	local name = line:sub(s, e - 1):gsub("^%.+", "")
	local head = name:match("^[%w_]+")
	if not head or vim.bo.filetype ~= "python" then
		return name
	end
	local rest = name:sub(#head + 1)
	for _, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
		local mod, alias = l:match("^%s*import%s+([%w_.]+)%s+as%s+([%w_]+)")
		if alias == head then
			return mod .. rest
		end
		local from, items = l:match("^%s*from%s+([%w_.]+)%s+import%s+(.+)$")
		if from then
			for item in items:gsub("#.*", ""):gsub("[()]", ""):gmatch("[^,]+") do
				local n, a = item:match("^%s*([%w_]+)%s+as%s+([%w_]+)%s*$")
				n = n or item:match("^%s*([%w_]+)%s*$")
				if (a or n) == head then
					return from .. "." .. n .. rest
				end
			end
		end
	end
	return name
end

map("n", "<leader>y", function()
	local name = full_name_under_cursor()
	if name == "" then
		return
	end
	vim.fn.setreg("+", name)
	vim.notify("Copied: " .. name)
end, { desc = "Copy full name under cursor (for search)" })
