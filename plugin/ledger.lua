if vim.g.loaded_ledger_nvim then
  return
end
vim.g.loaded_ledger_nvim = true

-- Plugin entry point (placeholder for future commands/autocmds).
vim.api.nvim_create_user_command("LedgerShowAST", function()
  require("ledger").show_ast(0)
end, {})

vim.api.nvim_create_user_command("LedgerFormat", function()
  require("ledger").format_buffer_inplace(0)
end, {})

vim.api.nvim_create_user_command("LedgerSelectDate", function(opts)
  require("ledger").select_transactions_command(opts.args, 0)
end, { nargs = "?" })

vim.api.nvim_create_user_command("LedgerReport", function(opts)
  require("ledger").report_command(opts.args, 0)
end, { nargs = "?" })

vim.api.nvim_create_user_command("LedgerSelectPayee", function()
  require("ledger").select_payee_at_cursor(0)
end, {})

vim.api.nvim_create_user_command("LedgerSelectAmount", function()
  require("ledger").select_amount_at_cursor(0)
end, {})

vim.api.nvim_create_user_command("LedgerAddEntry", function()
  require("ledger").add_entry_from_history(0)
end, {})
