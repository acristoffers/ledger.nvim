-- ledger.nvim utilities

---@class LedgerAmount
---@field type "amount"
---@field quantity? string
---@field commodity? string
---@field raw? string

---@class LedgerPosting
---@field type "posting"
---@field account string
---@field amount? LedgerAmount
---@field price? LedgerAmount
---@field cost? LedgerAmount
---@field note? string
---@field range? table

---@class LedgerMetadata
---@field key string
---@field value string
---@field marker string
---@field range? table

---@class LedgerTransaction
---@field type "transaction"
---@field date string
---@field aux_date? string
---@field status? string
---@field code? string
---@field payee? string
---@field note? string
---@field postings LedgerPosting[]
---@field meta LedgerMetadata[]
---@field range? table
---@field file? string

---@class LedgerAst
---@field type "ledger"
---@field children table[]
---@field errors table[]

---@alias LedgerAccount string
---@alias LedgerCommodity string

---@class LedgerAmountMap
---@field [LedgerAccount] table<LedgerCommodity, number>

local M = {}

---@param date string?
---@return string
function M.normalize_date(date)
  if not date then
    return ""
  end
  return date:gsub("-", "/")
end

---@param year integer
---@param month integer
---@param day integer
---@return string
local function format_date(year, month, day)
  return string.format("%04d/%02d/%02d", year, month, day)
end

---@param quantity string?
---@return number? Parsed numeric value, or nil if not parseable.
local function parse_quantity(quantity)
  if not quantity then
    return nil
  end
  local s = quantity:gsub("%s+", "")
  local has_comma = s:find(",", 1, true)
  local has_dot = s:find(".", 1, true)
  if has_comma and has_dot then
    s = s:gsub("%.", "")
    s = s:gsub(",", ".")
  elseif has_comma and not has_dot then
    s = s:gsub(",", ".")
  end
  return tonumber(s)
end

---@param a string?
---@param b string?
---@return boolean True if a <= b after date normalization.
local function is_date_lte(a, b)
  local da = M.normalize_date(a)
  local db = M.normalize_date(b)
  return da ~= "" and db ~= "" and da <= db
end

---@param txn LedgerTransaction
---@return table[] effects List of { account, commodity, amount }.
local function collect_transaction_effects(txn)
  local effects = {}
  local known = {}
  local missing = {}

  for _, posting in ipairs(txn.postings or {}) do
    if posting.amount and posting.amount.quantity and posting.amount.commodity then
      local qty = parse_quantity(posting.amount.quantity)
      if qty then
        table.insert(known, { posting = posting, qty = qty, commodity = posting.amount.commodity })
      end
    else
      table.insert(missing, posting)
    end
  end

  for _, item in ipairs(known) do
    table.insert(effects, {
      account = item.posting.account or "",
      commodity = item.commodity,
      amount = item.qty,
    })
  end

  if #missing == 1 and #known > 0 then
    local commodity = known[1].commodity
    local sum = 0
    for _, item in ipairs(known) do
      if item.commodity ~= commodity then
        commodity = nil
        break
      end
      sum = sum + item.qty
    end
    if commodity then
      table.insert(effects, {
        account = missing[1].account or "",
        commodity = commodity,
        amount = -sum,
      })
    end
  end

  return effects
end

---@param map LedgerAmountMap
---@param account string
---@param commodity string
---@param amount number?
local function add_amount(map, account, commodity, amount)
  if account == "" or commodity == "" or amount == nil then
    return
  end
  map[account] = map[account] or {}
  map[account][commodity] = (map[account][commodity] or 0) + amount
end

-- Returns a list of { start = <line>, ["end"] = <line> } for transactions
-- matching the given date in the buffer. Line numbers are 1-based.
---@param bufnr? integer
---@param date string Target date (YYYY/MM/DD or YYYY-MM-DD).
---@return table[] ranges List of { start, end } line ranges (1-based).
function M.transaction_ranges_by_date(bufnr, date)
  bufnr = bufnr or 0
  local target = M.normalize_date(date)
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast or not ast.children then
    return {}
  end
  local bufname = vim.api.nvim_buf_get_name(bufnr)

  local ranges = {}
  for _, node in ipairs(ast.children) do
    if node.type == "transaction"
      and M.normalize_date(node.date) == target
      and (node.file == bufname or bufname == "")
    then
      local start = node.range and node.range.start and node.range.start.line or nil
      local finish = start or 1
      for _, posting in ipairs(node.postings or {}) do
        local pline = posting.range and posting.range.start and posting.range.start.line or nil
        if pline and pline > finish then
          finish = pline
        end
      end
      if node.meta then
        for _, meta in ipairs(node.meta) do
          local mline = meta.range and meta.range.start and meta.range.start.line or nil
          if mline and mline > finish then
            finish = mline
          end
        end
      end
      if start then
        table.insert(ranges, { start = start, ["end"] = finish })
      end
    end
  end

  return ranges
end

---@param node LedgerTransaction
---@return integer|nil Inclusive end line for the transaction.
local function transaction_end_line(node)
  local finish = node.range and node.range.start and node.range.start.line or nil
  if not finish then
    return nil
  end
  for _, posting in ipairs(node.postings or {}) do
    local pline = posting.range and posting.range.start and posting.range.start.line or nil
    if pline and pline > finish then
      finish = pline
    end
  end
  for _, meta in ipairs(node.meta or {}) do
    local mline = meta.range and meta.range.start and meta.range.start.line or nil
    if mline and mline > finish then
      finish = mline
    end
  end
  return finish
end

-- Returns the transaction node under the cursor, or nil if none.
---@param bufnr? integer
---@return LedgerTransaction|nil Transaction under cursor, or nil.
function M.transaction_at_cursor(bufnr)
  bufnr = bufnr or 0
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast or not ast.children then
    return nil
  end
  local bufname = vim.api.nvim_buf_get_name(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local line = cursor[1]

  for _, node in ipairs(ast.children) do
    if node.type == "transaction" and (node.file == bufname or bufname == "") then
      local start = node.range and node.range.start and node.range.start.line or nil
      local finish = transaction_end_line(node)
      if start and finish and line >= start and line <= finish then
        return node
      end
    end
  end

  return nil
end

---@param bufnr? integer
---@return table|nil range Table with start_col/end_col (0-based) and line (1-based).
function M.payee_range_at_cursor(bufnr)
  bufnr = bufnr or 0
  local node = M.transaction_at_cursor(bufnr)
  if not node or not node.payee then
    return nil
  end
  local start_line = node.range and node.range.start and node.range.start.line or nil
  if not start_line then
    return nil
  end
  local line = vim.api.nvim_buf_get_lines(bufnr, start_line - 1, start_line, false)[1] or ""
  local s, e = line:find(node.payee, 1, true)
  if not s then
    return nil
  end
  return { line = start_line, start_col = s - 1, end_col = e }
end

---@param bufnr? integer
---@return table|nil range Table with start_col/end_col (0-based) and line (1-based).
function M.amount_range_at_cursor(bufnr)
  bufnr = bufnr or 0
  local ast = vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil
  if not ast or not ast.children then
    return nil
  end
  local bufname = vim.api.nvim_buf_get_name(bufnr)
  local cursor = vim.api.nvim_win_get_cursor(0)
  local line_nr = cursor[1]
  local txn = nil
  for _, node in ipairs(ast.children) do
    if node.type == "transaction" and (node.file == bufname or bufname == "") then
      local start = node.range and node.range.start and node.range.start.line or nil
      local finish = transaction_end_line(node)
      if start and finish and line_nr >= start and line_nr <= finish then
        txn = node
        break
      end
    end
  end

  if not txn then
    return nil
  end

  local line_candidates = {}
  for _, posting in ipairs(txn.postings or {}) do
    local prange = posting.range and posting.range.start and posting.range.start.line or nil
    if prange == line_nr and posting.amount_range then
      table.insert(line_candidates, posting.amount_range)
    end
  end

  if #line_candidates > 0 then
    table.sort(line_candidates, function(a, b)
      return a.start_col < b.start_col
    end)
    local m = line_candidates[1]
    return { line = line_nr, start_col = m.start_col, end_col = m.end_col }
  end

  for _, posting in ipairs(txn.postings or {}) do
    if posting.amount_range and posting.range and posting.range.start then
      return { line = posting.range.start.line, start_col = posting.amount_range.start_col, end_col = posting.amount_range.end_col }
    end
  end

  return nil
end

-- Returns a map: account -> commodity -> amount for the given date.
---@param ast LedgerAst
---@param date string Target date (YYYY/MM/DD or YYYY-MM-DD).
---@param bank_accounts? string[]
---@return LedgerAmountMap changes_map Map of per-account deltas for that date.
function M.changes_by_date(ast, date, bank_accounts)
  local target = M.normalize_date(date)
  local changes = {}
  if not ast or not ast.children then
    return changes
  end
  local bank_set = nil
  if bank_accounts then
    bank_set = {}
    for _, acct in ipairs(bank_accounts) do
      bank_set[acct] = true
    end
  end
  for _, node in ipairs(ast.children) do
    if node.type == "transaction" and M.normalize_date(node.date) == target then
      for _, eff in ipairs(collect_transaction_effects(node)) do
        if not bank_set or bank_set[eff.account] then
          add_amount(changes, eff.account, eff.commodity, eff.amount)
        end
      end
    end
  end
  return changes
end

-- Returns a map: account -> commodity -> amount for configured bank accounts,
-- summing all transactions up to and including the given date.
---@param ast LedgerAst
---@param date string Target date (YYYY/MM/DD or YYYY-MM-DD).
---@param bank_accounts string[]
---@return LedgerAmountMap totals_map Map of per-account totals up to that date.
function M.bank_totals_by_date(ast, date, bank_accounts)
  local target = M.normalize_date(date)
  local totals = {}
  if not ast or not ast.children or not bank_accounts then
    return totals
  end
  local bank_set = {}
  for _, acct in ipairs(bank_accounts) do
    bank_set[acct] = true
  end
  for _, node in ipairs(ast.children) do
    if node.type == "transaction" and is_date_lte(node.date, target) then
      for _, eff in ipairs(collect_transaction_effects(node)) do
        if bank_set[eff.account] then
          add_amount(totals, eff.account, eff.commodity, eff.amount)
        end
      end
    end
  end
  return totals
end

---@param ast LedgerAst
---@param regex string
---@param bufnr? integer
---@return LedgerTransaction[]|nil matches
---@return string|nil err
function M.transactions_by_payee(ast, regex, bufnr)
  bufnr = bufnr or 0
  if not ast or not ast.children then
    return {}
  end
  local ok, re = pcall(vim.regex, "\\c" .. regex)
  if not ok then
    return nil, "invalid payee regex"
  end
  local bufname = vim.api.nvim_buf_get_name(bufnr)
  local matches = {}
  for _, node in ipairs(ast.children) do
    if node.type == "transaction" and (node.file == bufname or bufname == "") then
      local payee = node.payee or ""
      if re:match_str(payee) then
        table.insert(matches, node)
      end
    end
  end
  return matches
end

---@param ast LedgerAst
---@param bufnr? integer
---@return LedgerTransaction|nil
function M.most_recent_transaction(ast, bufnr)
  bufnr = bufnr or 0
  if not ast or not ast.children then
    return nil
  end
  local bufname = vim.api.nvim_buf_get_name(bufnr)
  local latest
  local latest_date = ""
  for _, node in ipairs(ast.children) do
    if node.type == "transaction" and (node.file == bufname or bufname == "") then
      local date = M.normalize_date(node.date)
      if date ~= "" and date >= latest_date then
        latest = node
        latest_date = date
      end
    end
  end
  return latest
end

---Parse a date input in DD/MM/YYYY, DD/MM, or DD (using current month/year).
---Empty input means today. Returns YYYY/MM/DD or nil on failure.
---@param input string|nil
---@return string|nil
function M.parse_date_input(input)
  if input == nil then
    return nil
  end
  local trimmed = input:gsub("^%s+", ""):gsub("%s+$", "")
  local now = os.date("*t")
  if trimmed == "" then
    return format_date(now.year, now.month, now.day)
  end

  local d, m, y
  local parts = {}
  for part in trimmed:gmatch("([^/]+)") do
    table.insert(parts, part)
  end

  if #parts == 1 then
    d = tonumber(parts[1])
    m = now.month
    y = now.year
  elseif #parts == 2 then
    d = tonumber(parts[1])
    m = tonumber(parts[2])
    y = now.year
  elseif #parts == 3 then
    d = tonumber(parts[1])
    m = tonumber(parts[2])
    y = tonumber(parts[3])
  else
    return nil
  end

  if not d or not m or not y then
    return nil
  end

  if d < 1 or d > 31 or m < 1 or m > 12 or y < 1 then
    return nil
  end

  return format_date(y, m, d)
end

return M
