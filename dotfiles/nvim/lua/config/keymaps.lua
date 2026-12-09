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
