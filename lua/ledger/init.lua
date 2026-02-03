---@class LedgerNvimOpts
---@field filetypes? string[] Filetypes to watch (autoparse). Defaults to { "ledger" }.
---@field patterns? string[] Deprecated. Use `filetypes` instead.
---@field bank_accounts? string[] List of bank accounts used for totals (exact account names).

---@alias LedgerAccount string
---@alias LedgerCommodity string

---@class LedgerAmountMap
---@field [LedgerAccount] table<LedgerCommodity, number>

---@class LedgerReportRow
---@field account LedgerAccount
---@field commodity LedgerCommodity
---@field amount number

---@alias LedgerReportRows LedgerReportRow[]

---@class LedgerPickerItem
---@field display string
---@field txn table

local M = {}

---@type LedgerNvimOpts
M.opts = {}

---@param opts? LedgerNvimOpts
function M.setup(opts)
  M.opts = vim.tbl_deep_extend("force", M.opts, opts or {})
  M.opts.bank_accounts = M.opts.bank_accounts or {}

  local parser = require("ledger.parser")

  local group = vim.api.nvim_create_augroup("LedgerNvim", { clear = true })
  local filetypes = M.opts.filetypes or { "ledger" }

  vim.api.nvim_create_autocmd("FileType", {
    group = group,
    pattern = filetypes,
    callback = function(args)
      vim.api.nvim_buf_create_user_command(args.buf, "LedgerShowAST", function()
        require("ledger").show_ast(args.buf)
      end, {})

      vim.api.nvim_buf_create_user_command(args.buf, "LedgerFormat", function()
        require("ledger").format_buffer_inplace(args.buf)
      end, {})

      vim.api.nvim_buf_create_user_command(args.buf, "LedgerSelectDate", function(fopts)
        require("ledger").select_transactions_command(fopts.args, args.buf)
      end, { nargs = "?" })

      vim.api.nvim_buf_create_user_command(args.buf, "LedgerReport", function(fopts)
        require("ledger").report_command(fopts.args, args.buf)
      end, { nargs = "?" })

      vim.api.nvim_buf_create_user_command(args.buf, "LedgerSelectPayee", function()
        require("ledger").select_payee_at_cursor(args.buf)
      end, {})

      vim.api.nvim_buf_create_user_command(args.buf, "LedgerSelectAmount", function()
        require("ledger").select_amount_at_cursor(args.buf)
      end, {})

      vim.api.nvim_buf_create_user_command(args.buf, "LedgerAddEntry", function()
        require("ledger").add_entry_from_history(args.buf)
      end, {})

      vim.b[args.buf].ledger_ast = parser.parse_buffer(args.buf)

      vim.api.nvim_create_autocmd({ "BufWritePost", "InsertLeave", "TextChanged" }, {
        group = group,
        buffer = args.buf,
        callback = function(buf_args)
          vim.b[buf_args.buf].ledger_ast = parser.parse_buffer(buf_args.buf)
        end,
      })
    end,
  })
end

---@param bufnr? integer
---@return table ast Parsed ledger AST (see `ledger.parser` types).
function M.parse_buffer(bufnr)
  local parser = require("ledger.parser")
  local ast = parser.parse_buffer(bufnr)
  if bufnr then
    vim.b[bufnr].ledger_ast = ast
  end
  return ast
end

---@param bufnr? integer
---@return nil
function M.show_ast(bufnr)
  local parser = require("ledger.parser")
  bufnr = bufnr or 0
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast then
    ast = parser.parse_buffer(bufnr)
    vim.b[bufnr].ledger_ast = ast
  end
  local bufname = vim.api.nvim_buf_get_name(bufnr)
  local filtered = { type = "ledger", children = {}, errors = {} }

  for _, node in ipairs(ast.children or {}) do
    if node.file == bufname or bufname == "" then
      table.insert(filtered.children, node)
    end
  end

  for _, err in ipairs(ast.errors or {}) do
    if err.file == bufname or bufname == "" then
      table.insert(filtered.errors, err)
    end
  end

  parser.show_ast(filtered)
end

---@param bufnr? integer
---@return string[] lines Formatted ledger lines.
function M.format_buffer(bufnr)
  bufnr = bufnr or 0
  local formatter = require("ledger.format")
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast then
    local parser = require("ledger.parser")
    ast = parser.parse_buffer(bufnr)
    vim.b[bufnr].ledger_ast = ast
  end
  return formatter.format_buffer(bufnr, ast)
end

---@param bufnr? integer
---@return nil
function M.format_buffer_inplace(bufnr)
  bufnr = bufnr or 0
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast then
    local parser = require("ledger.parser")
    ast = parser.parse_buffer(bufnr)
    vim.b[bufnr].ledger_ast = ast
  end
  local lines = M.format_buffer(bufnr)
  if not lines or #lines == 0 then
    return
  end
  vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, lines)
end

---@param date string Target date (YYYY/MM/DD or YYYY-MM-DD).
---@param bufnr? integer
---@return nil
function M.select_transactions_by_date(date, bufnr)
  if not date or date == "" then
    vim.notify("ledger.nvim: missing date for selection", vim.log.levels.WARN)
    return
  end
  bufnr = bufnr or 0
  local utils = require("ledger.utils")
  local ranges = utils.transaction_ranges_by_date(bufnr, date)
  if #ranges == 0 then
    vim.notify("ledger.nvim: no transactions found for date " .. date, vim.log.levels.INFO)
    return
  end

  local first = ranges[1]
  local last = ranges[#ranges]

  vim.api.nvim_win_set_cursor(0, { first.start, 0 })
  vim.cmd("normal! V")
  vim.api.nvim_win_set_cursor(0, { last["end"], 0 })
end

---@param date? string Target date. If nil/empty, infers date from cursor.
---@param bufnr? integer
---@return nil
function M.select_transactions_command(date, bufnr)
  bufnr = bufnr or 0
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast then
    local parser = require("ledger.parser")
    ast = parser.parse_buffer(bufnr)
    vim.b[bufnr].ledger_ast = ast
  end
  local target = date
  if not target or target == "" then
    local utils = require("ledger.utils")
    local node = utils.transaction_at_cursor(bufnr)
    if not node or not node.date then
      vim.notify("ledger.nvim: no transaction under cursor", vim.log.levels.WARN)
      return
    end
    target = node.date
  end
  M.select_transactions_by_date(target, bufnr)
end

---@param date string Target date (YYYY/MM/DD or YYYY-MM-DD).
---@param bufnr? integer
---@return LedgerAmountMap changes_map Map of per-account deltas for that date (filtered to configured bank accounts).
function M.daily_changes_by_date(date, bufnr)
  bufnr = bufnr or 0
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast then
    local parser = require("ledger.parser")
    ast = parser.parse_buffer(bufnr)
    vim.b[bufnr].ledger_ast = ast
  end
  local utils = require("ledger.utils")
  return utils.changes_by_date(ast, date, M.opts.bank_accounts)
end

---@param date string Target date (YYYY/MM/DD or YYYY-MM-DD).
---@param bufnr? integer
---@return LedgerAmountMap totals_map Map of per-account totals up to that date.
function M.bank_totals_by_date(date, bufnr)
  bufnr = bufnr or 0
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast then
    local parser = require("ledger.parser")
    ast = parser.parse_buffer(bufnr)
    vim.b[bufnr].ledger_ast = ast
  end
  local utils = require("ledger.utils")
  return utils.bank_totals_by_date(ast, date, M.opts.bank_accounts)
end

---@param amount number?
---@return string
local function format_amount(amount)
  if amount == nil then
    return ""
  end
  return string.format("%.2f", amount)
end

---@param map LedgerAmountMap
---@return LedgerReportRows
local function map_to_rows(map)
  local rows = {}
  local accounts = {}
  for account, _ in pairs(map) do
    table.insert(accounts, account)
  end
  table.sort(accounts)
  for _, account in ipairs(accounts) do
    local commodities = {}
    for commodity, _ in pairs(map[account] or {}) do
      table.insert(commodities, commodity)
    end
    table.sort(commodities)
    for _, commodity in ipairs(commodities) do
      table.insert(rows, {
        account = account,
        commodity = commodity,
        amount = map[account][commodity],
      })
    end
  end
  return rows
end

---@param rows LedgerReportRows
---@return string[]
local function render_table(rows)
  local lines = {
    "| Account | Commodity | Amount |",
    "|---------|----------|--------|",
  }
  for _, row in ipairs(rows) do
    table.insert(lines, string.format("| %s | %s | %s |", row.account, row.commodity, format_amount(row.amount)))
  end
  return lines
end

---@param date string Target date (YYYY/MM/DD or YYYY-MM-DD).
---@param bufnr? integer
---@return nil
function M.show_daily_report(date, bufnr)
  if not date or date == "" then
    vim.notify("ledger.nvim: missing date for report", vim.log.levels.WARN)
    return
  end
  bufnr = bufnr or 0
  local changes = M.daily_changes_by_date(date, bufnr)
  local totals = M.bank_totals_by_date(date, bufnr)

  local lines = { "### Changes", "" }
  local change_rows = map_to_rows(changes)
  if #change_rows == 0 then
    table.insert(lines, "_No changes found._")
  else
    for _, line in ipairs(render_table(change_rows)) do
      table.insert(lines, line)
    end
  end

  table.insert(lines, "")
  table.insert(lines, "### Totals")
  table.insert(lines, "")

  local total_rows = map_to_rows(totals)
  if #total_rows == 0 then
    table.insert(lines, "_No totals found._")
  else
    for _, line in ipairs(render_table(total_rows)) do
      table.insert(lines, line)
    end
  end
  table.insert(lines, "")

  local buf = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
  vim.api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })
  vim.api.nvim_set_option_value("swapfile", false, { buf = buf })
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
  vim.api.nvim_set_option_value("filetype", "markdown", { buf = buf })

  local width = math.min(60, math.floor(vim.o.columns * 0.6))
  local height = math.min(#lines, math.floor(vim.o.lines * 0.6))
  local row = math.floor((vim.o.lines - height) / 2)
  local col = math.floor((vim.o.columns - width) / 2)

  local win = vim.api.nvim_open_win(buf, true, {
    relative = "editor",
    row = row,
    col = col,
    width = width,
    height = height,
    style = "minimal",
    border = "single",
  })

  vim.keymap.set("n", "q", function()
    if vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_close(win, true)
    end
  end, { buffer = buf, nowait = true, silent = true })
end

---@param date? string Target date. If nil/empty, infers date from cursor.
---@param bufnr? integer
---@return nil
function M.report_command(date, bufnr)
  local target = date
  bufnr = bufnr or 0
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast then
    local parser = require("ledger.parser")
    ast = parser.parse_buffer(bufnr)
    vim.b[bufnr].ledger_ast = ast
  end
  if not target or target == "" then
    local utils = require("ledger.utils")
    local node = utils.transaction_at_cursor(bufnr)
    if node and node.date then
      target = node.date
    else
      vim.notify("ledger.nvim: no transaction under cursor", vim.log.levels.WARN)
      return
    end
  end
  M.show_daily_report(target, bufnr)
end

---@param bufnr? integer
---@return nil
function M.select_payee_at_cursor(bufnr)
  bufnr = bufnr or 0
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast then
    local parser = require("ledger.parser")
    ast = parser.parse_buffer(bufnr)
    vim.b[bufnr].ledger_ast = ast
  end
  local utils = require("ledger.utils")
  local range = utils.payee_range_at_cursor(bufnr)
  if not range then
    vim.notify("ledger.nvim: no payee under cursor", vim.log.levels.WARN)
    return
  end
  vim.api.nvim_win_set_cursor(0, { range.line, range.start_col })
  vim.cmd("normal! v")
  vim.api.nvim_win_set_cursor(0, { range.line, math.max(range.start_col, range.end_col - 1) })
end

---@param bufnr? integer
---@return nil
function M.select_amount_at_cursor(bufnr)
  bufnr = bufnr or 0
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast then
    local parser = require("ledger.parser")
    ast = parser.parse_buffer(bufnr)
    vim.b[bufnr].ledger_ast = ast
  end
  local utils = require("ledger.utils")
  local range = utils.amount_range_at_cursor(bufnr)
  if not range then
    vim.notify("ledger.nvim: no amount found at or after cursor", vim.log.levels.WARN)
    return
  end
  vim.api.nvim_win_set_cursor(0, { range.line, range.start_col })
  vim.cmd("normal! v")
  vim.api.nvim_win_set_cursor(0, { range.line, math.max(range.start_col, range.end_col - 1) })
end

---@param txn table
---@param date string
---@param payee string
---@return table
local function clone_transaction(txn, date, payee)
  local copy = vim.deepcopy(txn)
  copy.date = date
  copy.payee = payee
  return copy
end

---@param items LedgerPickerItem[]
---@param on_choice fun(txn: table)
---@return nil
local function pick_transaction(items, on_choice)
  local ok_snacks, snacks = pcall(require, "snacks")
  if ok_snacks and snacks and snacks.picker and type(snacks.picker.pick) == "function" then
    local snack_items = {}
    for _, item in ipairs(items) do
      table.insert(snack_items, {
        text = item.txn.text,
        item = item,
        txn = item.txn,
        preview = {
          ft = "markdown",
          text = table.concat({
            "```ledger",
            item.display,
            "```",
          }, "\n"),
        },
      })
    end
    snacks.picker.pick({
      items = snack_items,
      format = "text",
      preview = "preview",
      layout = {
        layout = {
          box = "horizontal",
          width = 0.8,
          height = 0.9,
          border = "none",
          {
            box = "vertical",
            { win = "list", title = " Results ", border = "rounded" },
            { win = "input", height = 1, border = "rounded", title = "{title} {live} {flags}" },
          },
          {
            win = "preview",
            title = "{preview:Preview}",
            width = 0.7,
            min_width = 70,
            border = "rounded",
          },
        },
      },
      title = "Ledger Transactions",
      confirm = function(picker, item)
        if picker and picker.close then
          picker:close()
        end
        if not item then
          return
        end
        local chosen = item.txn or (item.item and item.item.txn) or (item.value and item.value.txn)
        if chosen then
          on_choice(chosen)
        end
      end,
    })
    return
  end

  local ok_telescope, pickers = pcall(require, "telescope.pickers")
  if ok_telescope then
    local action_state = require("telescope.actions.state")
    local actions = require("telescope.actions")
    local conf = require("telescope.config").values
    local finders = require("telescope.finders")
    local previewers = require("telescope.previewers")

    pickers
      .new({}, {
        prompt_title = "Ledger Transactions",
        finder = finders.new_table({
          results = items,
          entry_maker = function(item)
            return {
              value = item,
              display = item.txn.text,
              ordinal = item.txn.text,
            }
          end,
        }),
        sorter = conf.generic_sorter({}),
        previewer = previewers.new_buffer_previewer({
          title = "Preview",
          define_preview = function(self, entry, _)
            vim.api.nvim_set_option_value("filetype", "ledger", { buf = self.state.bufnr })
            vim.api.nvim_buf_set_lines(self.state.bufnr, 0, -1, false, vim.split(entry.value.display, "\n"))
          end,
        }),
        attach_mappings = function(prompt_bufnr, _)
          actions.select_default:replace(function()
            local selection = action_state.get_selected_entry()
            actions.close(prompt_bufnr)
            if selection and selection.value and selection.value.txn then
              on_choice(selection.value.txn)
            end
          end)
          return true
        end,
      })
      :find()
    return
  end

  local ok_mini, mini_pick = pcall(require, "mini.pick")
  if ok_mini then
    local mini_items = {}
    for _, item in ipairs(items) do
      local mini_item = { text = item.txn.text, value = item }
      table.insert(mini_items, mini_item)
    end
    mini_pick.start({
      source = {
        name = "Ledger Transactions",
        items = mini_items,
        preview = function(bufnr, item)
          vim.api.nvim_set_option_value("filetype", "ledger", { buf = bufnr })
          vim.api.nvim_buf_set_lines(bufnr, 0, -1, false, vim.split(item.value.display, "\n"))
        end,
        choose = function(item)
          if item then
            vim.schedule(function()
              on_choice(item.value.txn)
            end)
          end
        end,
      },
    })
    return
  end

  vim.notify("ledger.nvim: telescope.nvim or mini.pick is required", vim.log.levels.ERROR)
end

---Create a new entry by copying a past transaction or the most recent one.
---Prompts for date and payee (vim.ui.input).
---@param bufnr? integer
---@return nil
function M.add_entry_from_history(bufnr)
  bufnr = bufnr or 0
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast then
    local parser = require("ledger.parser")
    ast = parser.parse_buffer(bufnr)
    vim.b[bufnr].ledger_ast = ast
  end

  local utils = require("ledger.utils")
  vim.ui.input({ prompt = "Date (DD/MM/YYYY, DD/MM, or DD; empty=today): " }, function(date_input)
    if date_input == nil then
      return
    end
    local target_date = utils.parse_date_input(date_input)
    if not target_date then
      vim.notify("ledger.nvim: invalid date", vim.log.levels.WARN)
      return
    end
    vim.ui.input({ prompt = "Payee: " }, function(payee)
      if payee == nil then
        return
      end
      if payee == "" then
        vim.notify("ledger.nvim: missing payee", vim.log.levels.WARN)
        return
      end

      local matches, err = utils.transactions_by_payee(ast, payee, bufnr)
      if err then
        vim.notify("ledger.nvim: " .. err, vim.log.levels.WARN)
        return
      end
      table.sort(matches, function(a, b)
        local da = utils.normalize_date(a.date)
        local db = utils.normalize_date(b.date)
        return da > db -- reverse order: most recent first
      end)
      if #matches > 0 then
        local items = {}
        local formatter = require("ledger.format")
        for _, txn in ipairs(matches) do
          local lines = formatter.format_transaction(txn)
          local display = table.concat(lines, "\n")
          table.insert(items, {
            display = display ~= "" and display or string.format("%s %s", txn.date or "", txn.payee or ""),
            txn = txn,
          })
        end
        pick_transaction(items, function(selected)
          if not selected then
            return
          end
          local cloned = clone_transaction(selected, target_date, selected.payee or "")
          local lines = formatter.format_transaction(cloned)
          if #lines == 0 then
            return
          end
          local line_count = vim.api.nvim_buf_line_count(bufnr)
          local last_line = vim.api.nvim_buf_get_lines(bufnr, line_count - 1, line_count, false)[1] or ""
          local to_add = {}
          local offset = 1
          if last_line ~= "" then
            table.insert(to_add, "")
            offset = 2
          end
          for _, line in ipairs(lines) do
            table.insert(to_add, line)
          end
          vim.api.nvim_buf_set_lines(bufnr, line_count, line_count, false, to_add)
          vim.api.nvim_win_set_cursor(0, { line_count + offset, 0 })
          M.parse_buffer(bufnr)
        end)
      else
        local recent = utils.most_recent_transaction(ast, bufnr)
        local formatter = require("ledger.format")
        local txn
        if recent then
          txn = clone_transaction(recent, target_date, payee)
        else
          txn = {
            type = "transaction",
            date = target_date,
            payee = payee,
            postings = {
              {
                type = "posting",
                account = "Expenses:Other",
                amount = { type = "amount", quantity = "0", commodity = "EUR" },
              },
              {
                type = "posting",
                account = "Bank:Checking",
              },
            },
          }
        end
        local lines = formatter.format_transaction(txn)
        if #lines == 0 then
          return
        end
        local line_count = vim.api.nvim_buf_line_count(bufnr)
        local last_line = vim.api.nvim_buf_get_lines(bufnr, line_count - 1, line_count, false)[1] or ""
        local to_add = {}
        local offset = 1
        if last_line ~= "" then
          table.insert(to_add, "")
          offset = 2
        end
        for _, line in ipairs(lines) do
          table.insert(to_add, line)
        end
        vim.api.nvim_buf_set_lines(bufnr, line_count, line_count, false, to_add)
        vim.api.nvim_win_set_cursor(0, { line_count + offset, 0 })
        M.parse_buffer(bufnr)
      end
    end)
  end)
end

return M
