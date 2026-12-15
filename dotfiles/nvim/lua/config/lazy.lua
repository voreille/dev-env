-- ── lazy.nvim bootstrap ──────────────────────────────────────────────────────
local lazypath = vim.fn.stdpath("data") .. "/lazy/lazy.nvim"
if not vim.uv.fs_stat(lazypath) then
	local out = vim.fn.system({
		"git",
		"clone",
		"--filter=blob:none",
		"--branch=stable",
		"https://github.com/folke/lazy.nvim.git",
		lazypath,
	})
	if vim.v.shell_error ~= 0 then
		error("Failed to clone lazy.nvim:\n" .. out)
	end
end
vim.opt.rtp:prepend(lazypath)

-- ── Paths and Python interpreter helpers ─────────────────────────────────────
local dev_prefix = vim.env.DEV_ENV_PREFIX or vim.fn.expand("~/.local")
local python_tools = dev_prefix .. "/share/dev-env/python-tools/bin/python"

-- TinyTeX from bootstrap, for VimTeX/texlab even when nvim's shell predates the bashrc PATH entry.
for _, tex_bin in ipairs(vim.fn.glob(dev_prefix .. "/opt/dev-env/tinytex/bin/*", false, true)) do
	if not vim.env.PATH:find(tex_bin, 1, true) then
		vim.env.PATH = tex_bin .. ":" .. vim.env.PATH
	end
end

local function executable(path)
	return path and path ~= "" and vim.fn.executable(path) == 1
end

local function project_python()
	local candidates = {}

	-- Prefer the nearest uv/venv environment above the buffer. In a uv workspace the
	-- .venv sits at the workspace root, not next to each member's pyproject.toml.
	-- Buffers that aren't files (term://, diffview://, unnamed) search from the cwd.
	-- Stops before $HOME, so a ~/.venv doesn't win over an activated conda env.
	local name = vim.api.nvim_buf_get_name(0)
	local start = (name ~= "" and not name:find("://")) and vim.fs.dirname(name) or vim.fn.getcwd()
	local venv = vim.fs.find(".venv", { upward = true, type = "directory", path = start, stop = vim.env.HOME })[1]
	if venv then
		table.insert(candidates, venv .. "/bin/python")
	end

	-- Then an explicitly activated virtualenv.
	if vim.env.VIRTUAL_ENV and vim.env.VIRTUAL_ENV ~= "" then
		table.insert(candidates, vim.env.VIRTUAL_ENV .. "/bin/python")
	end

	-- Then an activated Conda environment.
	if vim.env.CONDA_PREFIX and vim.env.CONDA_PREFIX ~= "" then
		table.insert(candidates, vim.env.CONDA_PREFIX .. "/bin/python")
	end

	-- Global development tools environment.
	table.insert(candidates, python_tools)

	-- Final system fallback.
	table.insert(candidates, vim.fn.exepath("python3"))

	for _, python in ipairs(candidates) do
		if executable(python) then
			return python
		end
	end

	return "python3"
end

local function debug_python()
	for _, python in ipairs({ project_python(), python_tools }) do
		if executable(python) then
			vim.fn.system({ python, "-c", "import debugpy" })
			if vim.v.shell_error == 0 then
				return python
			end
		end
	end
	return project_python()
end

local function add_remote_python_targets(dap)
	local spec = vim.env.DAP_PYTHON_TARGETS
	if not spec or spec == "" then
		return
	end

	dap.configurations.python = dap.configurations.python or {}
	for item in spec:gmatch("[^,]+") do
		local name, host, port = item:match("^%s*([^=]+)=([^:]+):(%d+)%s*$")
		if name and host and port then
			table.insert(dap.configurations.python, {
				type = "python",
				request = "attach",
				name = "Attach: " .. name,
				connect = { host = host, port = tonumber(port) },
				justMyCode = false,
			})
		end
	end
end

-- IPython REPL for vim-slime: an nvim terminal in its own tab (<leader>iu), code on the left.
local ipython = { tab = nil, job = nil }

local function ipython_running()
	return ipython.job ~= nil and vim.fn.jobwait({ ipython.job }, 0)[1] == -1
end

local function ipython_cmd()
	-- uv projects get IPython on the fly; otherwise the project/conda python must have it.
	if vim.fn.filereadable("pyproject.toml") == 1 or vim.fn.filereadable("uv.lock") == 1 then
		return { "uv", "run", "--with", "ipython", "ipython" }
	end
	return { project_python(), "-m", "IPython" }
end

-- Start IPython in the current window and make it slime's target.
local function ipython_start()
	vim.cmd.enew()
	-- When nvim narrows (tmux M-x pane), shrink the code window instead: a narrower
	-- terminal truncates its scrollback for good.
	vim.wo.winfixwidth = true
	ipython.job = vim.fn.jobstart(ipython_cmd(), { term = true })
	vim.g.slime_default_config = { jobid = ipython.job, pid = vim.fn.jobpid(ipython.job) }
end

local function ipython_tab()
	if ipython.tab and vim.api.nvim_tabpage_is_valid(ipython.tab) then
		vim.api.nvim_set_current_tabpage(ipython.tab)
		if not ipython_running() then
			-- IPython exited: restart it in the tab's terminal window (or the right-most one).
			local wins = vim.api.nvim_tabpage_list_wins(0)
			local win = wins[#wins]
			for _, w in ipairs(wins) do
				if vim.bo[vim.api.nvim_win_get_buf(w)].buftype == "terminal" then
					win = w
				end
			end
			vim.api.nvim_set_current_win(win)
			ipython_start()
			vim.cmd("wincmd p")
		end
		return
	end
	-- slime's TermOpen hook must exist before the terminal starts.
	require("lazy").load({ plugins = { "vim-slime" } })
	vim.cmd("tab split")
	ipython.tab = vim.api.nvim_get_current_tabpage()
	vim.cmd("rightbelow vsplit")
	ipython_start()
	vim.cmd("wincmd p")
	-- Explorer on the left as in the editing tab, without taking focus.
	require("lazy").load({ plugins = { "neo-tree.nvim" } })
	pcall(vim.cmd, "Neotree show filesystem left")
end

-- For send keys: <Plug> mapping when IPython runs, else start it (sending to a REPL that is
-- still booting would get lost).
local function ipython_send(plug)
	return function()
		if ipython_running() then
			return plug
		end
		vim.schedule(function()
			ipython_tab()
			vim.notify("IPython started; send again once its prompt is up")
		end)
		return ""
	end
end

require("lazy").setup({
	-- ── Editor UI ───────────────────────────────────────────────────────────
	{
		"folke/which-key.nvim",
		event = "VeryLazy",
		opts = {
			delay = 300,
			spec = {
				{ "<leader>c", group = "config/code" },
				{ "<leader>d", group = "debug/diagnostics" },
				{ "<leader>f", group = "find/files" },
				{ "<leader>g", group = "git" },
				{ "<leader>l", group = "LSP" },
				{ "<leader>i", group = "ipython" },
                { "<leader>t", group = "tabs/tmux" },
			},
		},
	},
	{
		"Mofiqul/dracula.nvim",
		priority = 1000,
		config = function()
			vim.cmd.colorscheme("dracula")

			local highlights = {
				Function = { fg = "#50fa7b" },
				["@function"] = { fg = "#50fa7b" },
				["@function.call"] = { fg = "#50fa7b" },
				["@function.method"] = { fg = "#50fa7b" },
				["@function.method.call"] = { fg = "#50fa7b" },
				["@lsp.type.function.python"] = { fg = "#50fa7b" },
				["@lsp.type.method.python"] = { fg = "#50fa7b" },

				-- Diffs: Dracula draws changed text in the dim comment colour with no background.
				-- Shade the modified line faintly and the changed words as an orange block.
				-- Added lines: faint green without a text colour, so syntax colours stay visible
				-- (Dracula's dark-on-green turns a new file into one unreadable block).
				DiffAdd = { bg = "#2b3d33" },
				DiffDelete = { fg = "#5c3a44" },
				DiffChange = { bg = "#3a3d4d" },
				DiffText = { bg = "#ffb86c", fg = "#282a36", bold = true },

				-- Markdown heading bars (render-markdown links them to the Diff* groups by default):
				-- Dracula accents mixed 30% into the background.
				RenderMarkdownH1Bg = { bg = "#554a70" },
				RenderMarkdownH2Bg = { bg = "#34684b" },
				RenderMarkdownH3Bg = { bg = "#466372" },
				RenderMarkdownH4Bg = { bg = "#685546" },
				RenderMarkdownH5Bg = { bg = "#684261" },
				RenderMarkdownH6Bg = { bg = "#646850" },

				["@variable.parameter"] = {
					fg = "#ffb86c",
					italic = true,
				},
				["@lsp.type.parameter.python"] = {
					fg = "#ffb86c",
					italic = true,
				},

				["@type"] = { fg = "#8be9fd" },
				["@type.builtin"] = { fg = "#8be9fd" },
				["@type.definition"] = { fg = "#8be9fd" },
				["@constructor"] = { fg = "#8be9fd" },
				["@lsp.type.class.python"] = { fg = "#8be9fd" },

				["@variable.builtin"] = {
					fg = "#bd93f9",
					italic = true,
				},
				["@variable.member"] = { fg = "#8be9fd" },
				["@property"] = { fg = "#8be9fd" },

				-- Floating completion and signature windows.
				DevPopup = {
					fg = "#f8f8f2",
					bg = "#343746",
				},
				DevPopupBorder = {
					fg = "#bd93f9",
					bg = "#343746",
				},
				DevPopupSelection = {
					fg = "#f8f8f2",
					bg = "#44475a",
					bold = true,
				},
				TreesitterContext = {
					bg = "#343746",
				},
				TreesitterContextLineNumber = {
					fg = "#6272a4",
					bg = "#343746",
				},
				TreesitterContextBottom = {
					underline = true,
					sp = "#6272a4",
				},
				TreesitterContextLineNumberBottom = {
					underline = true,
					sp = "#6272a4",
				},
			}

			for group, opts in pairs(highlights) do
				vim.api.nvim_set_hl(0, group, opts)
			end
		end,
	},
	{
		-- Images in Kitty/Ghostty/WezTerm; detected at runtime, so a no-op in Alacritty.
		"folke/snacks.nvim",
		lazy = false,
		priority = 1000,
		opts = {
			image = {
				enabled = true,
				-- Math stays with render-markdown's Unicode converter for now.
				math = { enabled = false },
			},
		},
		init = function()
			-- Back to a hidden image buffer (<C-^>, :b) snacks re-sends the old placement, which
			-- Kitty over SSH leaves blank; re-attach like :e does (new placement, no data re-sent).
			local group = vim.api.nvim_create_augroup("DevEnvImageReattach", { clear = true })
			vim.api.nvim_create_autocmd("BufWinLeave", {
				group = group,
				callback = function(args)
					if vim.bo[args.buf].filetype == "image" then
						vim.b[args.buf].dev_env_image_hidden = true
					end
				end,
			})
			vim.api.nvim_create_autocmd("BufWinEnter", {
				group = group,
				callback = function(args)
					if vim.b[args.buf].dev_env_image_hidden then
						vim.b[args.buf].dev_env_image_hidden = nil
						Snacks.image.buf.attach(args.buf)
					end
				end,
			})
		end,
	},
	{
		"stevearc/aerial.nvim",
		opts = {
			highlight_on_hover = true,

			-- Full outline: AerialToggle float
			keymaps = {
				["<Esc>"] = "actions.close",
			},

			-- Compact navigator: AerialNavToggle
			nav = {
				keymaps = {
					["<Esc>"] = "actions.close",
					["q"] = "actions.close",
				},
			},
		},
		keys = {
			{
				"<leader>o",
				"<cmd>AerialToggle float<CR>",
				desc = "Document outline",
			},
		},
	},
	{
		"nvim-neo-tree/neo-tree.nvim",
		branch = "v3.x",
		dependencies = {
			"nvim-lua/plenary.nvim",
			"MunifTanjim/nui.nvim",
			"nvim-tree/nvim-web-devicons",
		},
		opts = {
			filesystem = {
				-- Keep the tree where it is when switching buffers; <leader>e still reveals on open.
				follow_current_file = { enabled = false },
				use_libuv_file_watcher = true,
			},
			window = {
				position = "left",
				width = 34,
				mappings = {
					["<space>"] = "none", -- free Space for <leader> mappings inside Neo-tree
					["l"] = "open",
					["h"] = "close_node",
					["Y"] = function(state)
						local node = state.tree:get_node()
						local path = node:get_id()

						-- Yank to both Neovim and the system clipboard.
						vim.fn.setreg('"', path)
						vim.fn.setreg("+", path)

						vim.notify("Yanked: " .. path)
					end,
				},
			},
		},
		keys = {
			{
				"<leader>e",
				function()
					-- From the tree: close it. Elsewhere: open/focus it on the current file (the
					-- tree doesn't follow files on its own, see follow_current_file).
					if vim.bo.filetype == "neo-tree" then
						vim.cmd("Neotree close")
					else
						vim.cmd("Neotree reveal filesystem left")
					end
				end,
				desc = "Explorer (reveal current file)",
			},
		},
	},
	{
		"stevearc/oil.nvim",
		opts = {
			default_file_explorer = true,
			view_options = { show_hidden = false },
		},
		keys = {
			{ "-", "<cmd>Oil<CR>", desc = "Parent directory" },
			{ "<leader>fo", "<cmd>Oil<CR>", desc = "Oil" },
		},
	},

	-- ── Search ──────────────────────────────────────────────────────────────
	{
		"ibhagwan/fzf-lua",
		dependencies = { "nvim-tree/nvim-web-devicons" },
		opts = {},
		keys = {
			{
				"<C-p>",
				function()
					require("fzf-lua").files()
				end,
				desc = "Find files",
			},
			{
				"<leader>ff",
				function()
					require("fzf-lua").files()
				end,
				desc = "Find files",
			},
			{
				"<leader>fg",
				function()
					require("fzf-lua").live_grep()
				end,
				desc = "Live grep",
			},
			{
				"<leader>fw",
				function()
					require("fzf-lua").grep_cword()
				end,
				desc = "Grep word under cursor",
			},
			{
				"<leader>b",
				function()
					require("fzf-lua").buffers()
				end,
				desc = "Buffers",
			},
			{
				"<leader>fr",
				function()
					require("fzf-lua").oldfiles()
				end,
				desc = "Recent files",
			},
			{
				"<leader>p",
				function()
					require("fzf-lua").lsp_document_symbols()
				end,
				desc = "All document symbols",
			},
			{
				"<leader>fs",
				function()
					require("fzf-lua").lsp_document_symbols()
				end,
				desc = "Document symbols",
			},
			{
				"<leader>fS",
				function()
					require("fzf-lua").lsp_workspace_symbols()
				end,
				desc = "Workspace symbols",
			},
			{
				"<leader>cn",
				function()
					require("fzf-lua").files({
						cwd = vim.fn.stdpath("config"),
						prompt = "Neovim config> ",
					})
				end,
				desc = "Config: Neovim",
			},
		},
	},

	-- ── Git ─────────────────────────────────────────────────────────────────
	{
		"lewis6991/gitsigns.nvim",
		event = { "BufReadPre", "BufNewFile" },

		opts = {
			signcolumn = true,
			numhl = true,
			linehl = false,
		},

		keys = {
			{
				"]h",
				function()
					require("gitsigns").nav_hunk("next")
				end,
				desc = "Next git hunk",
			},
			{
				"[h",
				function()
					require("gitsigns").nav_hunk("prev")
				end,
				desc = "Previous git hunk",
			},
			{
				"<leader>gp",
				function()
					require("gitsigns").preview_hunk()
				end,
				desc = "Preview git hunk",
			},
			{
				"<leader>gs",
				function()
					require("gitsigns").stage_hunk()
				end,
				desc = "Stage git hunk",
			},
			{
				"<leader>gr",
				function()
					require("gitsigns").reset_hunk()
				end,
				desc = "Reset git hunk",
			},
			{
				"<leader>gb",
				function()
					require("gitsigns").blame_line()
				end,
				desc = "Git blame line",
			},
			{
				"<leader>gd",
				function()
					require("gitsigns").diffthis(nil, { vertical = true })
				end,
				desc = "Git diff file",
			},
			{
				"<leader>gD",
				function()
					require("gitsigns").diffthis("~1", { vertical = true })
				end,
				desc = "Git diff file against HEAD",
			},
			{
				"<leader>gB",
				function()
					require("gitsigns").change_base("@{upstream}", true)
				end,
				desc = "Gitsigns: compare to upstream",
			},
			{
				"<leader>gR",
				function()
					require("gitsigns").change_base(nil, true)
				end,
				desc = "Gitsigns: compare to HEAD (default)",
			},
		},
	},
	{
		"sindrets/diffview.nvim",
		cmd = { "DiffviewOpen", "DiffviewFileHistory" },
		keys = {
			{
				"<leader>go",
				function()
					-- Outgoing changes: commits not yet pushed (falls back to main if no upstream)
					vim.fn.system({ "git", "rev-parse", "--abbrev-ref", "@{upstream}" })
					local base = vim.v.shell_error == 0 and "@{upstream}" or "main"
					vim.cmd("DiffviewOpen " .. base .. "...HEAD")
				end,
				desc = "Git outgoing changes",
			},
			{ "<leader>gv", "<cmd>DiffviewOpen<CR>", desc = "Git uncommitted changes" },
			{ "<leader>gh", "<cmd>DiffviewFileHistory %<CR>", desc = "Git file history" },
			{ "<leader>gH", "<cmd>DiffviewFileHistory<CR>", desc = "Git repo history" },
			{ "<leader>gq", "<cmd>DiffviewClose<CR>", desc = "Git close diffview" },
		},
		opts = {
			keymaps = {
				-- In a diff window: <leader>gt drops the diff colours (plain code, e.g. to read a
				-- new file) and brings them back. gf (built in) opens the file in the editing tab.
				view = {
					{
						"n",
						"<leader>gt",
						function()
							vim.cmd(vim.wo.diff and "diffoff" or "diffthis")
						end,
						{ desc = "Git toggle diff colours" },
					},
				},
			},
		},
	},

	-- ── LSP, completion, formatting ─────────────────────────────────────────
	{
		"mason-org/mason.nvim",
		opts = {
			-- Prefer bootstrap-managed binaries over Mason shims.
			PATH = "append",
		},
	},
	{
		"WhoIsSethDaniel/mason-tool-installer.nvim",
		dependencies = { "mason-org/mason.nvim" },
		opts = {
			ensure_installed = {
				"stylua",
				"yamlfmt",
				"google-java-format",
				"shfmt",
				"texlab",
			},
		},
	},
	{
		"neovim/nvim-lspconfig",
		dependencies = { "saghen/blink.cmp" },
		config = function()
			local capabilities = require("blink.cmp").get_lsp_capabilities()

			vim.lsp.config("pyright", {
				capabilities = capabilities,
				before_init = function(_, config)
					config.settings.python.pythonPath = project_python()
				end,
				settings = {
					python = {
						pythonPath = project_python(),
						analysis = {
							autoSearchPaths = true,
							useLibraryCodeForTypes = true,
							typeCheckingMode = "standard",
						},
					},
				},
			})
			vim.lsp.config("ruff", { capabilities = capabilities })
			-- Completion/diagnostics only; VimTeX does the building.
			vim.lsp.config("texlab", { capabilities = capabilities })
			vim.lsp.enable({ "pyright", "ruff", "texlab" })

			vim.api.nvim_create_autocmd("LspAttach", {
				group = vim.api.nvim_create_augroup("DevEnvLspMaps", { clear = true }),
				callback = function(args)
					local function lsp_map(lhs, rhs, desc)
						vim.keymap.set("n", lhs, rhs, { buffer = args.buf, desc = desc })
					end
					lsp_map("gd", vim.lsp.buf.definition, "Go to definition")
					lsp_map("gD", vim.lsp.buf.declaration, "Go to declaration")
					lsp_map("gr", vim.lsp.buf.references, "References")
					lsp_map("K", vim.lsp.buf.hover, "Hover")
					lsp_map("<leader>rn", vim.lsp.buf.rename, "Rename")
					lsp_map("<leader>ca", vim.lsp.buf.code_action, "Code action")
				end,
			})
		end,
	},
	{
		"saghen/blink.cmp",
		version = "1.*",

		opts = {
			-- Tab accepts the menu item; with no menu it falls through to Copilot's Tab.
			keymap = { preset = "super-tab" },

			sources = {
				default = { "lsp", "path", "snippets", "buffer" },
			},

			completion = {
				menu = {
					border = "rounded",
					winblend = 0,
					winhighlight = table.concat({
						"Normal:DevPopup",
						"FloatBorder:DevPopupBorder",
						"CursorLine:DevPopupSelection",
						"Search:None",
					}, ","),
				},

				documentation = {
					auto_show = true,
					auto_show_delay_ms = 300,

					window = {
						border = "rounded",
						winblend = 0,
						winhighlight = table.concat({
							"Normal:DevPopup",
							"FloatBorder:DevPopupBorder",
							"CursorLine:DevPopupSelection",
							"Search:None",
						}, ","),
					},
				},
			},

			signature = {
				enabled = true,

				window = {
					border = "rounded",
					winblend = 0,
					winhighlight = table.concat({
						"Normal:DevPopup",
						"FloatBorder:DevPopupBorder",
					}, ","),
				},
			},
		},
	},
	{
		"stevearc/conform.nvim",
		opts = {
			formatters_by_ft = {
				python = { "ruff_organize_imports", "ruff_format" },
				lua = { "stylua" },
				yaml = { "yamlfmt" },
				java = { "google-java-format" },
				sh = { "shfmt" },
				bash = { "shfmt" },
				-- Also hard-wraps lines longer than 80 columns.
				tex = { "tex-fmt" },
			},
			format_on_save = function(bufnr)
				if vim.bo[bufnr].filetype == "python" then
					return { timeout_ms = 3000, lsp_format = "fallback" }
				end
			end,
		},
		keys = {
			{
				"<leader>lf",
				function()
					require("conform").format({ async = true, lsp_format = "fallback" })
				end,
				desc = "Format file",
			},
		},
	},

	-- ── Debugging ───────────────────────────────────────────────────────────
	{
		"mfussenegger/nvim-dap",
		dependencies = {
			"mfussenegger/nvim-dap-python",
			{
				"rcarriga/nvim-dap-ui",
				dependencies = { "nvim-neotest/nvim-nio" },
			},
		},
		config = function()
			local dap = require("dap")
			local dapui = require("dapui")
			local dap_python = require("dap-python")
			local map = vim.keymap.set

			dap_python.setup(debug_python())
			dap_python.test_runner = "pytest"
			-- dap-python's built-in "file" / "file:args" entries set no cwd; run them from
			-- :pwd (the repo root) so relative paths behave like in launch.json.
			for _, c in ipairs(dap.configurations.python) do
				if c.request == "launch" then
					c.cwd = c.cwd or "${workspaceFolder}"
				end
			end
			add_remote_python_targets(dap)

			-- REPL: `.p <expr>` runs print(<expr>), plain str() output instead of the variable tree.
			-- `.df <expr>` prints a DataFrame summary: shape, dtypes, head, columns with nulls.
			-- Wrapped in a lambda so <expr> is evaluated once and no names leak into the frame.
			local df_summary = [[(lambda d: print(f"shape: {d.shape}\n\n{d.dtypes.to_string()}\n\n]]
				.. [[{d.head().to_string()}\n\nnulls:\n]]
				.. [[{(lambda n: n[n > 0].to_string() if n.any() else 'none')(d.isna().sum())}"))(%s)]]
			-- Assign on the module itself: dap.repl is a read-only proxy (writes don't reach it).
			local repl = require("dap.repl")
			repl.commands = vim.tbl_extend("force", repl.commands, {
				custom_commands = {
					[".p"] = function(expr)
						repl.execute("print(" .. expr .. ")")
					end,
					[".df"] = function(expr)
						repl.execute(df_summary:format(expr))
					end,
				},
			})

			dapui.setup({
				expand_lines = false,

				layouts = {
					{
						elements = {
							{ id = "scopes", size = 0.30 },
							{ id = "stacks", size = 0.30 },
							{ id = "breakpoints", size = 0.20 },
							{ id = "watches", size = 0.20 },
						},
						position = "left",
						size = 40,
					},
					{
						elements = {
							{ id = "repl", size = 0.50 },
							{ id = "console", size = 0.50 },
						},
						position = "bottom",
						size = 15,
					},
				},
			})

			-- Make the stopped line clearly visible using the colorscheme.
			vim.api.nvim_set_hl(0, "DapStoppedLine", {
				link = "Visual",
			})

			vim.fn.sign_define("DapStopped", {
				text = "▶",
				texthl = "DiagnosticOk",
				linehl = "DapStoppedLine",
				numhl = "DapStoppedLine",
			})

			-- Debugging happens in its own tab: the editing tab (Neo-tree, splits) is left alone,
			-- buffers are shared, and the tab stays open until closed with <leader>tq.
			local debug_tab, debug_win

			local function is_code_win(win)
				local buf = vim.api.nvim_win_get_buf(win)
				return vim.bo[buf].buftype == "" and vim.api.nvim_win_get_config(win).relative == ""
			end

			local function goto_debug_tab()
				if debug_tab and vim.api.nvim_tabpage_is_valid(debug_tab) then
					vim.api.nvim_set_current_tabpage(debug_tab)
				else
					-- Split from a code window, not from Neo-tree or a terminal.
					if not is_code_win(0) then
						pcall(vim.cmd, "wincmd p")
					end
					vim.cmd("tab split")
					debug_tab = vim.api.nvim_get_current_tabpage()
					debug_win = vim.api.nvim_get_current_win()
				end
				dapui.open()
			end

			-- Where to show the stopped line: always in the debug tab, in a window already showing
			-- that file, else in the tab's code window. Never jumps to the editing tab.
			dap.defaults.fallback.switchbuf = function(bufnr, line, column)
				goto_debug_tab()
				local win
				for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
					if vim.api.nvim_win_get_buf(w) == bufnr then
						win = w
						break
					end
				end
				if not win then
					if not (debug_win and vim.api.nvim_win_is_valid(debug_win)) then
						debug_win = vim.tbl_filter(is_code_win, vim.api.nvim_tabpage_list_wins(0))[1]
					end
					win = debug_win
				end
				if not win then
					return
				end
				vim.api.nvim_win_set_buf(win, bufnr)
				pcall(vim.api.nvim_win_set_cursor, win, { line, column - 1 })
				-- Keep focus in the REPL when stepping from it (.n, .c), like nvim-dap does.
				if vim.bo.filetype ~= "dap-repl" then
					vim.api.nvim_set_current_win(win)
				end
				vim.api.nvim_win_call(win, function()
					vim.cmd("normal! zv")
				end)
			end

			local has_last_debug_config = false

			dap.listeners.after.event_initialized["dapui_config"] = function()
				has_last_debug_config = true
				goto_debug_tab()
			end

			local function focus_dap_element(element)
				goto_debug_tab()
				dapui.open({ layout = 2 })

				local buffer = dapui.elements[element].buffer()
				local window = vim.fn.bufwinid(buffer)

				if window ~= -1 then
					vim.api.nvim_set_current_win(window)
					vim.cmd.startinsert()
				end
			end
			local function continue_or_run_last()
				if dap.session() then
					dap.continue()
				elseif has_last_debug_config then
					dap.run_last()
				else
					dap.continue()
				end
			end

			map("n", "<leader>dc", continue_or_run_last, {
				desc = "Debug: continue/run last",
			})

			map("n", "<leader>dC", dap.continue, {
				desc = "Debug: choose configuration",
			})

			map("n", "<leader>db", dap.toggle_breakpoint, {
				desc = "Debug: breakpoint",
			})

			map("n", "<leader>do", dap.step_over, {
				desc = "Debug: step over",
			})

			map("n", "<leader>di", dap.step_into, {
				desc = "Debug: step into",
			})

			map("n", "<leader>dO", dap.step_out, {
				desc = "Debug: step out",
			})

			-- Switch between the debug tab and the tab you came from (created on first use).
			map("n", "<leader>du", function()
				if vim.api.nvim_get_current_tabpage() == debug_tab then
					pcall(vim.cmd, "tabnext #")
				else
					goto_debug_tab()
				end
			end, {
				desc = "Debug: switch to/from debug tab",
			})

			map("n", "<leader>dr", function()
				focus_dap_element("repl")
			end, {
				desc = "Debug: focus REPL",
			})

			-- Value of the word under the cursor (or the visual selection) in a float.
			map({ "n", "v" }, "<leader>dh", function()
				dapui.eval()
			end, {
				desc = "Debug: evaluate under cursor",
			})

			map("n", "<leader>dt", dap_python.test_method, {
				desc = "Debug: test method",
			})
		end,
	},

	-- ── Treesitter ──────────────────────────────────────────────────────────
	{
		"nvim-treesitter/nvim-treesitter",
		branch = "main",
		lazy = false,
		build = ":TSUpdate lua python bash yaml json markdown markdown_inline latex",
		init = function()
			-- tree-sitter-lua uses main; apply this before Lazy's build command.
			vim.api.nvim_create_autocmd("User", {
				pattern = "TSUpdate",
				callback = function()
					require("nvim-treesitter.parsers").lua.install_info.revision = "main"
				end,
			})
		end,
		config = function()
			local treesitter = require("nvim-treesitter")
			require("nvim-treesitter.parsers").lua.install_info.revision = "main"

			treesitter.install({
				"lua",
				"python",
				"bash",
				"yaml",
				"json",
				"markdown",
				"markdown_inline",
				"latex",
			})

			vim.api.nvim_create_autocmd("FileType", {
				group = vim.api.nvim_create_augroup("DevEnvTreesitter", { clear = true }),
				pattern = { "python", "lua", "bash", "sh", "yaml", "json", "markdown" },
				callback = function(args)
					-- A parser can still be downloading on first launch; do not abort BufRead.
					pcall(vim.treesitter.start, args.buf)
				end,
			})
		end,
	},
	{
		"nvim-treesitter/nvim-treesitter-context",
		dependencies = {
			"nvim-treesitter/nvim-treesitter",
		},
		opts = {
			max_lines = 5,
			-- One line per scope, so class + method + inner blocks all fit.
			multiline_threshold = 1,
			mode = "cursor",
		},
	},

	-- ── Languages and filetypes ─────────────────────────────────────────────
	{
		-- LaTeX: continuous latexmk build on save (TinyTeX from bootstrap), errors in quickfix,
		-- TeX motions/text objects. Maps live under <localleader>l (",ll" build, ",lv" view).
		-- VimTeX must not be lazy-loaded.
		"lervag/vimtex",
		lazy = false,
		init = function()
			vim.g.vimtex_quickfix_open_on_warning = 0
			if vim.fn.executable("zathura") == 1 then
				-- Ctrl+click in zathura jumps to the source; ",lv" jumps to the PDF.
				-- "zathura" reuses the window via xdotool (X11 only); otherwise use zathura_simple.
				vim.g.vimtex_view_method = vim.fn.executable("xdotool") == 1 and "zathura" or "zathura_simple"
			elseif vim.env.SSH_CONNECTION then
				-- On an SSH server the PDF is shown by scripts/pdf-follow on the laptop: ",lv" leaves
				-- a request it picks up, and its zathura sends Ctrl+click back over ssh.
				vim.g.vimtex_view_method = "general"
				vim.g.vimtex_view_general_viewer = vim.fn.stdpath("config") .. "/scripts/vimtex-forward-request"
				vim.g.vimtex_view_general_options = "@line @col @tex @pdf"
			else
				vim.g.vimtex_view_enabled = 0
			end

			-- After Ctrl+click in zathura VimTeX focuses the terminal with xdotool, but first warps
			-- the mouse pointer onto it. Same window lookup as VimTeX's xdo_focus_vim, minus the
			-- `xdotool mousemove`.
			vim.cmd([[
				function! DevEnvVimtexFocusVim() dict abort
					if !executable('xdotool') || !executable('pstree') | return | endif
					if empty($TMUX)
						let l:pid = getpid()
					else
						let l:tty = trim(vimtex#jobs#capture('tmux display-message -p "#{client_tty}"')[0])
						let l:pid = str2nr(vimtex#jobs#capture('ps o pid t ' . split(l:tty, '/')[-1])[1])
					endif
					let l:pids = split(join(vimtex#jobs#capture('pstree -s -p ' . l:pid)), '\D\+')
					for l:p in reverse(l:pids[: index(l:pids, string(l:pid))])
						let l:ids = filter(reverse(vimtex#jobs#capture('xdotool search --onlyvisible --pid ' . l:p)), '!empty(v:val)')
						if !empty(l:ids)
							call vimtex#jobs#run('xdotool windowactivate ' . l:ids[0] . ' &')
							return l:ids[0]
						endif
					endfor
				endfunction
			]])
			vim.api.nvim_create_autocmd("User", {
				pattern = "VimtexEventInitPost",
				group = vim.api.nvim_create_augroup("DevEnvVimtexFocus", { clear = true }),
				command = "if exists('b:vimtex.viewer') | let b:vimtex.viewer.xdo_focus_vim = function('DevEnvVimtexFocusVim') | endif",
			})
			-- ",lv" with a local zathura also focuses it (on SSH, scripts/pdf-follow does that).
			vim.api.nvim_create_autocmd("User", {
				pattern = "VimtexEventView",
				group = vim.api.nvim_create_augroup("DevEnvVimtexFocusViewer", { clear = true }),
				command = "if exists('b:vimtex.viewer.xdo_focus_viewer') | call b:vimtex.viewer.xdo_focus_viewer() | endif",
			})

			-- Like Overleaf's full TeX Live, without installing it: when a build fails on a missing
			-- .sty/.cls/.bst/font, install the TeX Live package that provides it and rebuild.
			local install_missing = vim.fn.stdpath("config") .. "/scripts/tex-install-missing"
			vim.api.nvim_create_autocmd("User", {
				pattern = "VimtexEventCompileFailed",
				group = vim.api.nvim_create_augroup("DevEnvTexMissing", { clear = true }),
				callback = function()
					if vim.fn.exists("b:vimtex") == 0 then
						return
					end
					local function get_file(ext)
						return vim.fn.eval("b:vimtex.compiler.get_file('" .. ext .. "')")
					end
					local logs = vim.tbl_filter(function(f)
						return f ~= ""
					end, { get_file("log"), get_file("blg") })
					if #logs == 0 then
						return
					end

					local buf = vim.api.nvim_get_current_buf()
					vim.system(vim.list_extend({ install_missing }, logs), { text = true }, function(res)
						vim.schedule(function()
							if res.code ~= 0 then
								-- 1: nothing to install; stderr names files no package provides.
								if res.stderr ~= "" then
									vim.notify(vim.trim(res.stderr), vim.log.levels.WARN)
								end
								return
							end
							vim.notify(vim.trim(res.stdout:match("Installing[^\n]*") or "") .. ", rebuilding")
							if not vim.api.nvim_buf_is_valid(buf) then
								return
							end
							vim.api.nvim_buf_call(buf, function()
								local continuous = vim.fn.eval("b:vimtex.compiler.is_running()") == 1
								if continuous then
									vim.cmd("VimtexStop")
								end
								-- latexmk skips the rerun when no source changed, so drop its state file.
								vim.fn.delete(get_file("fdb_latexmk"))
								vim.cmd(continuous and "VimtexCompile" or "VimtexCompileSS")
							end)
						end)
					end)
				end,
			})
		end,
	},
	{
		"MeanderingProgrammer/render-markdown.nvim",
		ft = { "markdown" },
		dependencies = {
			"nvim-treesitter/nvim-treesitter",
			"nvim-tree/nvim-web-devicons",
		},
		opts = {
			-- Math is shown as one-line Unicode (x^2 -> x²) by our pylatexenc wrapper.
			latex = {
				converter = vim.fn.stdpath("config") .. "/scripts/tex2unicode",
				position = "center",
			},
			-- No raw HTML in notes; also avoids needing the html parser.
			html = { enabled = false },
		},
	},
	{
		"hat0uma/csvview.nvim",
		cmd = { "CsvViewEnable", "CsvViewDisable", "CsvViewToggle" },
		opts = {
			parser = { comments = { "#", "//" } },
			keymaps = {
				textobject_field_inner = { "if", mode = { "o", "x" } },
				textobject_field_outer = { "af", mode = { "o", "x" } },
				jump_next_field_end = { "<Tab>", mode = { "n", "v" } },
				jump_prev_field_end = { "<S-Tab>", mode = { "n", "v" } },
			},
		},
	},
	{
		"jpalardy/vim-slime",
		ft = { "python" },

		init = function()
			vim.g.slime_no_mappings = 1

			-- Accept both "#%%" and "# %%".
			vim.g.slime_cell_delimiter = "#\\s*%%"

			-- Send to the IPython terminal of the <leader>iu tab; ipython_start() points
			-- slime_default_config at it, so restarting IPython needs no reconfiguration.
			vim.g.slime_target = "neovim"
			vim.g.slime_dont_ask_default = 1

			-- IPython >= 5 handles bracketed paste itself (slime_python_ipython/%cpaste would print
			-- the paste escapes literally).
			vim.g.slime_bracketed_paste = 1
		end,

		keys = {
			{
				"<leader>iu",
				function()
					if vim.api.nvim_get_current_tabpage() == ipython.tab then
						pcall(vim.cmd, "tabnext #")
					else
						ipython_tab()
					end
				end,
				desc = "Switch to/from IPython tab",
			},
			{
				"<leader>ic",
				ipython_send("<Plug>SlimeSendCell"),
				expr = true,
				remap = true,
				desc = "Run current Python cell",
			},
			{
				"<leader>il",
				ipython_send("<Plug>SlimeLineSend"),
				expr = true,
				remap = true,
				desc = "Run current line",
			},
			{
				"<leader>is",
				ipython_send("<Plug>SlimeRegionSend"),
				mode = "x",
				expr = true,
				remap = true,
				desc = "Run selected Python code",
			},
			{
				"<leader>ij",
				function()
					vim.fn.search("^#\\s*%%", "W")
				end,
				desc = "Next Python cell",
			},
			{
				"<leader>ik",
				function()
					vim.fn.search("^#\\s*%%", "bW")
				end,
				desc = "Previous Python cell",
			},
			{
				"<leader>in",
				function()
					-- New "# %%" cell below the cursor, in insert mode on its first line.
					local row = vim.api.nvim_win_get_cursor(0)[1]
					vim.api.nvim_buf_set_lines(0, row, row, false, { "", "# %%", "" })
					vim.api.nvim_win_set_cursor(0, { row + 3, 0 })
					vim.cmd.startinsert()
				end,
				desc = "New Python cell",
			},
		},
	},

	-- ── AI ──────────────────────────────────────────────────────────────────
	{
		"github/copilot.vim",
		event = "InsertEnter",
		cmd = "Copilot",
		init = function()
			-- The server needs Node >= 22; with an older host node it runs a bundled binary that
			-- leaves a /tmp/github-copilot-* dir behind on every start. Use bootstrap's Node, and
			-- skip npx, which would start the server with the host node again.
			local node = dev_prefix .. "/opt/dev-env/node/bin/node"
			if executable(node) then
				vim.g.copilot_node_command = node
				vim.g.copilot_npx_command = ""
			end
		end,
	},
}, {
	checker = { enabled = false },
	change_detection = { notify = false },
})
