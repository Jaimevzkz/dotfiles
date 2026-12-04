return {
	{
		"williamboman/mason.nvim",
		config = function()
			require("mason").setup()

			-- mason-lspconfig only manages LSP servers, so non-LSP tools used by
			-- none-ls (linters/formatters) are installed here.
			-- `needs`: system executable Mason's installer requires. Tools are
			-- skipped on machines without it (e.g. the homelab server has no
			-- npm/unzip) instead of failing loudly on every startup.
			local tools = {
				{ "markdownlint", needs = "npm" }, -- markdown linting + --fix formatting
				{ "stylua", needs = "unzip" },
				-- nvim-treesitter's `main` branch shells out to the tree-sitter
				-- CLI to build parsers; without it every install fails with
				-- ENOENT: 'tree-sitter'.
				{ "tree-sitter-cli" },
			}

			local registry = require("mason-registry")
			registry.refresh(function()
				for _, tool in ipairs(tools) do
					if not tool.needs or vim.fn.executable(tool.needs) == 1 then
						local ok, pkg = pcall(registry.get_package, tool[1])
						if ok and not pkg:is_installed() then
							pkg:install()
						end
					end
				end
			end)
		end,
	},
	{
		"williamboman/mason-lspconfig.nvim",
		config = function()
			-- Note: `automatic_installation` is a v1 option and is ignored by
			-- mason-lspconfig v2 — use `ensure_installed` instead.
			--
			-- gopls is deliberately absent: Mason installs it with
			-- `go install golang.org/x/tools/gopls@latest`, and current gopls
			-- requires Go >= 1.26 while Tiledmedia's toolchain is 1.23.2, so the
			-- install always fails. It is wired up from GOPATH below instead.
			local ensure_installed = { "lua_ls", "marksman", "rust_analyzer", "tinymist" }
			-- jsonls is an npm package; skip it where npm is missing.
			if vim.fn.executable("npm") == 1 then
				table.insert(ensure_installed, "jsonls")
			end
			require("mason-lspconfig").setup({
				ensure_installed = ensure_installed,
				-- Servers are enabled in the nvim-lspconfig block below, only when
				-- their requirements are met; don't let mason-lspconfig bypass that.
				automatic_enable = false,
			})
		end,
	},
	{
		"neovim/nvim-lspconfig",
		config = function()
			-- The LSP log is append-only and never rotated; left on it grows to
			-- gigabytes and Neovim then nags about it on every startup. Raise this
			-- to "warn" or "debug" temporarily when debugging a server.
			vim.lsp.log.set_level("off")

			local capabilities = require("cmp_nvim_lsp").default_capabilities()

			-- These are nvim-lspconfig config names (see `:h lspconfig-all`),
			-- not Mason package names. Previously `lua_language_server` and
			-- `json_lsp` were used, which do not exist, so those two servers
			-- never started.
			local servers = {
				"lua_ls",
				"jsonls",
				"marksman", -- markdown: links, headings, references
				"kotlin_lsp",
				"rust_analyzer",
				"tinymist",
			}

			-- Extra system tools a server needs besides its own binary.
			local requires = { rust_analyzer = "cargo" }
			-- Binary for servers whose lspconfig `cmd` is a function.
			local binaries = { jsonls = "vscode-json-language-server" }

			-- Only enable a server whose binary exists (on PATH or in Mason's bin
			-- dir, which may not be on PATH yet at this point) and whose extra
			-- requirement is met. Otherwise opening that filetype errors on
			-- machines without it (e.g. the homelab server has no npm/cargo).
			local mason_bin = vim.fn.stdpath("data") .. "/mason/bin/"
			local function available(server)
				local cmd = vim.lsp.config[server] and vim.lsp.config[server].cmd
				local bin = binaries[server] or (type(cmd) == "table" and cmd[1])
				if bin and vim.fn.executable(bin) == 0 and not vim.uv.fs_stat(mason_bin .. bin) then
					return false
				end
				return not requires[server] or vim.fn.executable(requires[server]) == 1
			end

			for _, server in ipairs(servers) do
				vim.lsp.config[server] = {
					capabilities = capabilities,
				}
				if available(server) then
					vim.lsp.enable(server)
				end
			end

			-- Markdown is errors-only (see the markdownlint source in none-ls.lua):
			-- drop anything below ERROR before it reaches vim.diagnostic, so it
			-- never shows up in signs, underlines or tiny-inline-diagnostic.
			vim.lsp.config["marksman"] = {
				capabilities = capabilities,
				handlers = {
					["textDocument/publishDiagnostics"] = function(err, result, ctx)
						if result and result.diagnostics then
							result.diagnostics = vim.tbl_filter(function(diagnostic)
								-- LSP DiagnosticSeverity: 1 = Error
								return diagnostic.severity == 1
							end, result.diagnostics)
						end
						return vim.lsp.diagnostic.on_publish_diagnostics(err, result, ctx)
					end,
				},
			}

			-- gopls: use the binary built against Tiledmedia's Go toolchain rather
			-- than a Mason-managed one (see the mason-lspconfig block above).
			-- Prefer $PATH, then fall back to GOPATH/bin for when Neovim is
			-- started outside a login shell and the Tiledmedia dirs are missing
			-- from $PATH.
			local gopls = vim.fn.exepath("gopls")
			if gopls == "" then
				local gopath = vim.trim(vim.fn.system({ "go", "env", "GOPATH" }))
				if vim.v.shell_error == 0 and gopath ~= "" then
					local candidate = vim.fs.joinpath(gopath, "bin", "gopls")
					if vim.uv.fs_stat(candidate) then
						gopls = candidate
					end
				end
			end

			if gopls ~= "" then
				vim.lsp.config["gopls"] = {
					capabilities = capabilities,
					cmd = { gopls },
				}
				vim.lsp.enable("gopls")
			end

			-- Keymaps
			vim.keymap.set("n", "K", vim.lsp.buf.hover, {})
			vim.keymap.set("n", "gd", vim.lsp.buf.definition, {})
			vim.keymap.set({ "n", "v" }, "<leader>ca", vim.lsp.buf.code_action, {})
			vim.keymap.set("n", "<leader>d", vim.diagnostic.open_float, { desc = "Show diagnostic" })
		end,
	},
}
