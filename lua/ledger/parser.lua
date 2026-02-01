-- ledger.nvim parser
--
-- This is a best-effort parser for the Ledger CLI file format. It aims to be
-- robust and useful rather than perfectly faithful to every edge case of the
-- specification. The parser is line-oriented and tolerant of unknown syntax;
-- unknown lines are still represented in the AST so tooling can degrade
-- gracefully.
--
-- AST OVERVIEW
--
-- Root node:
--   {
--     type = "ledger",
--     files = { <file-path> = true, ... }, -- all parsed files
--     children = { <node>, ... },
--     errors = { <error-node>, ... },
--   }
--
-- Common node shape:
--   {
--     type = <string>,
--     file = <string>,
--     range = { start = { line = <int>, col = <int> }, ["end"] = { line = <int>, col = <int> } },
--     text = <string>, -- original line when applicable
--     ... type-specific fields ...
--   }
--
-- Node types (best-effort coverage):
--   comment:
--     { type="comment", text=..., marker=";"|"#" }
--
--   include:
--     { type="include", target=..., resolved=..., missing=<bool> }
--
--   directive:
--     Generic directive for unsupported/unknown directives.
--     { type="directive", name=..., args=... }
--
--   commodity:
--     { type="commodity", symbol=..., name=... }
--
--   account:
--     { type="account", name=..., meta={...} }
--
--   price:
--     Ledger "P" directive:
--     { type="price", date=..., commodity=..., amount={ quantity=..., commodity=... } }
--
--   default_commodity:
--     { type="default_commodity", commodity=... }
--
--   alias:
--     { type="alias", from=..., to=... }
--
--   tag_block:
--     { type="tag_block", tag=..., children={...} }
--
--   apply_block:
--     { type="apply_block", expr=..., children={...} }
--
--   transaction:
--     {
--       type="transaction",
--       date=..., aux_date=..., status="*"|"!"|nil,
--       code=..., payee=..., note=...,
--       postings={ <posting>, ... },
--       meta={...},
--     }
--
--   posting:
--     {
--       type="posting",
--       account=..., amount={ quantity=..., commodity=... }|nil,
--       price={ quantity=..., commodity=... }|nil,
--       cost={ quantity=..., commodity=... }|nil,
--       lot=..., note=...,
--     }
--
--   metadata:
--     Ledger metadata lines beginning with "  ;" or "  #" and containing "key: value"
--     are normalized into { key=..., value=... } under a transaction or account.
--
--   unknown:
--     { type="unknown", text=... }
--
-- ERROR nodes (non-fatal):
--   { type="error", message=..., file=..., range=... }
--
---@class LedgerRangePoint
---@field line integer
---@field col integer

---@class LedgerRange
---@field start LedgerRangePoint
---@field ["end"] LedgerRangePoint

---@class LedgerAmount
---@field type "amount"
---@field quantity? string
---@field commodity? string
---@field raw? string

---@class LedgerAmountRange
---@field start_col integer 0-based inclusive
---@field end_col integer 0-based exclusive

---@class LedgerPosting
---@field type "posting"
---@field account string
---@field amount? LedgerAmount
---@field price? LedgerAmount
---@field cost? LedgerAmount
---@field note? string
---@field amount_range? LedgerAmountRange
---@field range? LedgerRange
---@field file? string
---@field text? string

---@class LedgerMetadata
---@field key string
---@field value string
---@field marker string
---@field range? LedgerRange
---@field file? string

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
---@field range? LedgerRange
---@field file? string
---@field text? string
---@field blank_before? integer

---@class LedgerAst
---@field type "ledger"
---@field files table
---@field children table[]
---@field errors table[]

---@class LedgerInclude
---@field type "include"
---@field file string
---@field range LedgerRange
---@field text string
---@field target string
---@field resolved string
---@field missing boolean
---@field blank_before? integer

---@class LedgerComment
---@field type "comment"
---@field file string
---@field range LedgerRange
---@field text string
---@field marker string
---@field blank_before? integer

---@class LedgerDirective
---@field type "directive"
---@field file string
---@field range LedgerRange
---@field text string
---@field name string
---@field args string
---@field blank_before? integer

---@class LedgerPrice
---@field type "price"
---@field file string
---@field range LedgerRange
---@field text string
---@field date string
---@field commodity string
---@field amount? LedgerAmount
---@field blank_before? integer

---@class LedgerCommodity
---@field type "commodity"
---@field file string
---@field range LedgerRange
---@field text string
---@field symbol string
---@field name string
---@field blank_before? integer

---@class LedgerAccount
---@field type "account"
---@field file string
---@field range LedgerRange
---@field text string
---@field name string
---@field meta table
---@field blank_before? integer

---@class LedgerAlias
---@field type "alias"
---@field file string
---@field range LedgerRange
---@field text string
---@field from string
---@field to string
---@field blank_before? integer

---@class LedgerDefaultCommodity
---@field type "default_commodity"
---@field file string
---@field range LedgerRange
---@field text string
---@field commodity string
---@field blank_before? integer

---@class LedgerTagBlock
---@field type "tag_block"
---@field file string
---@field range LedgerRange
---@field text string
---@field tag string
---@field children table[]
---@field blank_before? integer

---@class LedgerApplyBlock
---@field type "apply_block"
---@field file string
---@field range LedgerRange
---@field text string
---@field expr string
---@field children table[]
---@field blank_before? integer

local M = {}

---@param s string
---@return string
local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

---@param path string
---@return string
local function dirname(path)
  local dir = path:match("^(.*)/")
  if not dir or dir == "" then
    return "."
  end
  return dir
end

---@param lnum integer
---@param line string
---@return LedgerRange
local function range_for_line(lnum, line)
  return { start = { line = lnum, col = 1 }, ["end"] = { line = lnum, col = #line + 1 } }
end

---@param text string
---@return LedgerAmount|nil
local function parse_amount(text)
  -- Best-effort: <number> <commodity>
  local quantity, commodity = text:match("^%s*([%+%-]?[%d%.,]+)%s+([^%s]+)%s*$")
  if quantity and commodity then
    return { type = "amount", quantity = quantity, commodity = commodity }
  end
  return nil
end

---@param line string
---@return LedgerMetadata|nil
local function parse_metadata(line)
  -- Format: ; key: value or # key: value
  local marker, key, value = line:match("^%s*([;#])%s*([^:]+):%s*(.+)$")
  if marker and key then
    return { key = trim(key), value = trim(value), marker = marker }
  end
  return nil
end

---@param target string
---@param base_dir string
---@return string
local function resolve_include(target, base_dir)
  local expanded = vim.fn.expand(target)
  if expanded:sub(1, 1) == "/" then
    return expanded
  end
  return vim.fn.fnamemodify(base_dir .. "/" .. expanded, ":p")
end

---@param ast LedgerAst
---@param file string
---@param lnum integer
---@param line string
---@param message string
local function add_error(ast, file, lnum, line, message)
  table.insert(ast.errors, {
    type = "error",
    file = file,
    message = message,
    range = range_for_line(lnum, line),
  })
end

---@param line string
---@return boolean
local function is_transaction_header(line)
  -- YYYY/MM/DD or YYYY-MM-DD, optional = for auxiliary date
  return line:match("^%d%d%d%d[/%-]%d%d[/%-]%d%d") ~= nil
end

---@param line string
---@return table|nil
local function parse_transaction_header(line)
  -- Example: 2024/01/02 * (CODE) Payee ; note
  local date, rest = line:match("^(%d%d%d%d[/%-]%d%d[/%-]%d%d)%s*(.*)$")
  if not date then
    return nil
  end
  local aux_date
  if rest:match("^=%d%d%d%d[/%-]%d%d[/%-]%d%d") then
    aux_date, rest = rest:match("^=(%d%d%d%d[/%-]%d%d[/%-]%d%d)%s*(.*)$")
  end
  local status
  if rest:match("^[*!]") then
    status, rest = rest:match("^([*!])%s*(.*)$")
  end
  local code
  if rest:match("^%(") then
    code, rest = rest:match("^%(([^)]+)%)%s*(.*)$")
  end
  local payee, note
  if rest:match("%s+;+") then
    payee, note = rest:match("^(.-)%s+;+(.*)$")
    payee = trim(payee or "")
    note = trim(note or "")
  else
    payee = trim(rest)
  end
  return {
    date = date,
    aux_date = aux_date,
    status = status,
    code = code,
    payee = payee,
    note = note,
  }
end

---@param line string
---@return LedgerPosting|nil
local function parse_posting(line)
  -- Posting lines are indented. Example:
  --   Assets:Bank  100 USD  @@ 0.9 EUR
  local indent, rest = line:match("^(%s+)(.+)$")
  if not indent then
    return nil
  end
  local account, tail = rest:match("^([^%s].-)%s%s+(.*)$")
  if not account then
    account, tail = rest, nil
  end
  local amount, price, cost
  local note
  local amount_range

  if tail then
    -- Split off inline comment
    local before_comment, comment = tail:match("^(.-)%s+;+(.*)$")
    if before_comment then
      tail = trim(before_comment)
      note = trim(comment)
    end

    -- Parse cost ({}) and price (@ or @@)
    -- Very permissive, keeps raw chunks if unknown.
    local cost_text = tail:match("%{(.-)%}")
    if cost_text then
      cost = parse_amount(cost_text) or { type = "amount", raw = trim(cost_text) }
      tail = (tail:gsub("%{.-%}", ""))
    end

    local price_text = tail:match("@@?%s+([^@]+)$")
    if price_text then
      price = parse_amount(price_text) or { type = "amount", raw = trim(price_text) }
      tail = trim(tail:gsub("@@?%s+[^@]+$", ""))
    end

    if tail ~= "" then
      amount = parse_amount(tail) or { type = "amount", raw = trim(tail) }
    end
  end

  if amount then
    local number_text = nil
    if amount.quantity then
      number_text = amount.quantity
    elseif amount.raw then
      local num = amount.raw:match("([%+%-]?[%d%.,]+)")
      number_text = num
    end
    if number_text then
      local s, e = line:find(number_text, 1, true)
      if s and e then
        amount_range = { start_col = s - 1, end_col = e }
      end
    end
  end

  return {
    type = "posting",
    account = trim(account),
    amount = amount,
    price = price,
    cost = cost,
    note = note,
    amount_range = amount_range,
  }
end

---@param lines string[]
---@param file string
---@param state table
---@param base_dir string
local function parse_lines(lines, file, state, base_dir)
  local ast = state.ast
  local current_txn
  local current_block

  for i, line in ipairs(lines) do
    local lnum = i
    local trimmed = trim(line)
    local range = range_for_line(lnum, line)

    if trimmed == "" then
      current_txn = nil
      current_block = nil
      state.blank_count = (state.blank_count or 0) + 1
    elseif trimmed:match("^[;#]") then
      local node = {
        type = "comment",
        file = file,
        range = range,
        text = line,
        marker = trimmed:sub(1, 1),
      }
      node.blank_before = state.blank_count or 0
      state.blank_count = 0
      table.insert(ast.children, node)
    elseif is_transaction_header(trimmed) then
      local header = parse_transaction_header(trimmed)
      if not header then
        add_error(ast, file, lnum, line, "failed to parse transaction header")
        local node = { type = "unknown", file = file, range = range, text = line }
        node.blank_before = state.blank_count or 0
        state.blank_count = 0
        table.insert(ast.children, node)
      else
        current_txn = {
          type = "transaction",
          file = file,
          range = range,
          text = line,
          date = header.date,
          aux_date = header.aux_date,
          status = header.status,
          code = header.code,
          payee = header.payee,
          note = header.note,
          postings = {},
          meta = {},
        }
        current_txn.blank_before = state.blank_count or 0
        state.blank_count = 0
        table.insert(ast.children, current_txn)
      end
    elseif current_txn and line:match("^%s+") then
      local meta = parse_metadata(trimmed)
      if meta then
        meta.range = range
        meta.file = file
        table.insert(current_txn.meta, meta)
      else
        local posting = parse_posting(line)
        if posting then
          posting.file = file
          posting.range = range
          posting.text = line
          table.insert(current_txn.postings, posting)
        else
          local node = { type = "unknown", file = file, range = range, text = line }
          node.blank_before = state.blank_count or 0
          state.blank_count = 0
          table.insert(ast.children, node)
        end
      end
    elseif trimmed:match("^include%s+") then
      local target = trim(trimmed:gsub("^include%s+", ""))
      local resolved = resolve_include(target, base_dir)
      local missing = (vim.fn.filereadable(resolved) == 0)
      local node = {
        type = "include",
        file = file,
        range = range,
        text = line,
        target = target,
        resolved = resolved,
        missing = missing,
      }
      node.blank_before = state.blank_count or 0
      state.blank_count = 0
      table.insert(ast.children, node)
      if not missing then
        if not state.seen[resolved] then
          state.seen[resolved] = true
          local ok, data = pcall(vim.fn.readfile, resolved)
          if ok and data then
            table.insert(state.files, resolved)
            parse_lines(data, resolved, state, dirname(resolved))
          else
            add_error(ast, resolved, 1, "", "failed to read included file")
          end
        end
      else
        add_error(ast, file, lnum, line, "include target missing")
      end
    elseif trimmed:match("^P%s+") then
      local _, rest = trimmed:match("^(P)%s+(.+)$")
      local date, commodity, amount = rest:match("^(%d%d%d%d[/%-]%d%d[/%-]%d%d)%s+([^%s]+)%s+(.+)$")
      local amount_node = amount and (parse_amount(amount) or { type = "amount", raw = trim(amount) }) or nil
      local node = {
        type = "price",
        file = file,
        range = range,
        text = line,
        date = date,
        commodity = commodity,
        amount = amount_node,
      }
      node.blank_before = state.blank_count or 0
      state.blank_count = 0
      table.insert(ast.children, node)
    elseif trimmed:match("^D%s+") then
      local commodity = trim(trimmed:gsub("^D%s+", ""))
      local node = {
        type = "default_commodity",
        file = file,
        range = range,
        text = line,
        commodity = commodity,
      }
      node.blank_before = state.blank_count or 0
      state.blank_count = 0
      table.insert(ast.children, node)
    elseif trimmed:match("^commodity%s+") then
      local symbol, name = trimmed:match("^commodity%s+([^%s]+)%s*(.*)$")
      local node = {
        type = "commodity",
        file = file,
        range = range,
        text = line,
        symbol = symbol,
        name = trim(name or ""),
      }
      node.blank_before = state.blank_count or 0
      state.blank_count = 0
      table.insert(ast.children, node)
    elseif trimmed:match("^account%s+") then
      local name = trim(trimmed:gsub("^account%s+", ""))
      local node = {
        type = "account",
        file = file,
        range = range,
        text = line,
        name = name,
        meta = {},
      }
      node.blank_before = state.blank_count or 0
      state.blank_count = 0
      table.insert(ast.children, node)
    elseif trimmed:match("^alias%s+") then
      local from, to = trimmed:match("^alias%s+(.+)%s+(.+)$")
      local node = {
        type = "alias",
        file = file,
        range = range,
        text = line,
        from = trim(from or ""),
        to = trim(to or ""),
      }
      node.blank_before = state.blank_count or 0
      state.blank_count = 0
      table.insert(ast.children, node)
    elseif trimmed:match("^tag%s+") then
      local tag = trim(trimmed:gsub("^tag%s+", ""))
      current_block = { type = "tag_block", file = file, range = range, text = line, tag = tag, children = {} }
      current_block.blank_before = state.blank_count or 0
      state.blank_count = 0
      table.insert(ast.children, current_block)
    elseif trimmed == "end tag" then
      current_block = nil
      local node = { type = "directive", file = file, range = range, text = line, name = "end tag", args = "" }
      node.blank_before = state.blank_count or 0
      state.blank_count = 0
      table.insert(ast.children, node)
    elseif trimmed:match("^apply%s+") then
      local expr = trim(trimmed:gsub("^apply%s+", ""))
      current_block = { type = "apply_block", file = file, range = range, text = line, expr = expr, children = {} }
      current_block.blank_before = state.blank_count or 0
      state.blank_count = 0
      table.insert(ast.children, current_block)
    elseif trimmed == "end apply" then
      current_block = nil
      local node = { type = "directive", file = file, range = range, text = line, name = "end apply", args = "" }
      node.blank_before = state.blank_count or 0
      state.blank_count = 0
      table.insert(ast.children, node)
    elseif current_block and line:match("^%s+") then
      table.insert(current_block.children, { type = "unknown", file = file, range = range, text = line })
    else
      local node = { type = "directive", file = file, range = range, text = line, name = trim(trimmed:match("^(%S+)") or ""), args = trim(trimmed:gsub("^%S+", "")) }
      node.blank_before = state.blank_count or 0
      state.blank_count = 0
      table.insert(ast.children, node)
    end
  end
end

---@param bufnr? integer
---@return LedgerAst
function M.parse_buffer(bufnr)
  bufnr = bufnr or 0
  local file = vim.api.nvim_buf_get_name(bufnr)
  local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
  local ast = { type = "ledger", files = {}, children = {}, errors = {} }
  local state = { ast = ast, seen = {}, files = {} }

  if file ~= "" then
    state.seen[file] = true
    table.insert(state.files, file)
  end

  parse_lines(lines, file ~= "" and file or "(buffer)", state, dirname(file ~= "" and file or "."))

  for _, f in ipairs(state.files) do
    ast.files[f] = true
  end

  return ast
end

---@param s string
---@return string
local function escape_string(s)
  s = s:gsub("\\", "\\\\"):gsub("\n", "\\n"):gsub('"', '\\"')
  return '"' .. s .. '"'
end

---@param node any
---@param indent? integer
---@return string
local function sexpr(node, indent)
  indent = indent or 0
  local pad = string.rep("  ", indent)
  if type(node) ~= "table" then
    return pad .. tostring(node)
  end

  local parts = { pad .. "(" .. (node.type or "node") }
  local function add_kv(key, value)
    if value == nil then
      return
    end
    local val
    if type(value) == "table" and value.type then
      val = "\n" .. sexpr(value, indent + 1)
    elseif type(value) == "table" then
      val = escape_string(vim.inspect(value))
    else
      val = escape_string(tostring(value))
    end
    table.insert(parts, " " .. key .. "=" .. val)
  end

  if node.date then add_kv("date", node.date) end
  if node.aux_date then add_kv("aux_date", node.aux_date) end
  if node.status then add_kv("status", node.status) end
  if node.code then add_kv("code", node.code) end
  if node.payee then add_kv("payee", node.payee) end
  if node.note then add_kv("note", node.note) end
  if node.account then add_kv("account", node.account) end
  if node.target then add_kv("target", node.target) end
  if node.commodity then add_kv("commodity", node.commodity) end
  if node.symbol then add_kv("symbol", node.symbol) end
  if node.name then add_kv("name", node.name) end
  if node.expr then add_kv("expr", node.expr) end
  if node.tag then add_kv("tag", node.tag) end
  if node.message then add_kv("message", node.message) end
  if node.quantity then add_kv("quantity", node.quantity) end
  if node.raw then add_kv("raw", node.raw) end
  if node.amount then add_kv("amount", node.amount) end
  if node.price then add_kv("price", node.price) end
  if node.cost then add_kv("cost", node.cost) end

  local list_fields = { "children", "postings", "meta", "errors" }
  for _, key in ipairs(list_fields) do
    local list = node[key]
    if type(list) == "table" and #list > 0 then
      table.insert(parts, "\n" .. pad .. "  (" .. key)
      for _, child in ipairs(list) do
        table.insert(parts, "\n" .. sexpr(child, indent + 2))
      end
      table.insert(parts, "\n" .. pad .. "  )")
    end
  end

  table.insert(parts, ")")
  return table.concat(parts, "")
end

---@param ast LedgerAst
---@return string
function M.ast_to_sexpr(ast)
  return sexpr(ast, 0)
end

---@param ast LedgerAst
function M.show_ast(ast)
  local bufname = "ledger.nvim:ast"
  local existing = vim.fn.bufnr(bufname)
  local buf
  if existing ~= -1 and vim.api.nvim_buf_is_loaded(existing) then
    buf = existing
  else
    buf = vim.api.nvim_create_buf(false, true)
    vim.api.nvim_buf_set_name(buf, bufname)
    vim.api.nvim_set_option_value("buftype", "nofile", { buf = buf })
    vim.api.nvim_set_option_value("bufhidden", "wipe", { buf = buf })
    vim.api.nvim_set_option_value("swapfile", false, { buf = buf })
  end

  local win = vim.fn.bufwinid(buf)
  if win == -1 then
    vim.cmd("vsplit")
    win = vim.api.nvim_get_current_win()
    vim.api.nvim_win_set_buf(win, buf)
    vim.api.nvim_win_set_width(win, math.max(40, math.floor(vim.o.columns * 0.35)))
  end

  local lines = vim.split(M.ast_to_sexpr(ast), "\n", { plain = true })
  vim.api.nvim_set_option_value("modifiable", true, { buf = buf })
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.api.nvim_set_option_value("modifiable", false, { buf = buf })
  vim.api.nvim_set_option_value("filetype", "lisp", { buf = buf })
end

return M
