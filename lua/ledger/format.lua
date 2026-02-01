-- ledger.nvim formatter
--
-- Pretty-printer for Ledger entries (transactions). It reorders entries by
-- date ascending (older first, newer last). For the same date, it sorts by
-- payee while keeping the original order stable otherwise.
--
-- Output format (example):
-- 2026/01/01 * Payee
--   Expenses:Other                                      14.38 EUR
--   Bank:Checking
--
---@class LedgerFormatMap
---@field [string] table

---@class LedgerFormatPostingParts
---@field amount_text? string
---@field quantity? string
---@field commodity? string
---@field suffix string

local M = {}

---@param s string
---@return string
local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

---@param s string
---@return integer
local function text_width(s)
  return vim.fn.strdisplaywidth(s)
end

---@param node table Ledger AST node (comment/include/price/etc).
---@return string
local function normalize_comment(node)
  if node.text and node.text ~= "" then
    return node.text
  end
  return node.marker or ";"
end

---@param date string?
---@return string
local function normalize_date(date)
  if not date then
    return ""
  end
  return date:gsub("-", "/")
end

---@param amount table? Ledger amount-like table.
---@return string
local function format_amount_value(amount)
  if not amount then
    return ""
  end
  if amount.quantity and amount.commodity then
    return amount.quantity .. " " .. amount.commodity
  end
  if amount.raw then
    return amount.raw
  end
  return ""
end

---@param amount table? Ledger amount-like table.
---@return string
local function format_amount(amount)
  if not amount then
    return ""
  end
  if amount.quantity and amount.commodity then
    return string.format("%s %s", amount.quantity, amount.commodity)
  end
  if amount.raw then
    return amount.raw
  end
  return ""
end

---@param node table Ledger directive-like node.
---@return string
local function format_directive(node)
  local name = node.name or ""
  local args = trim(node.args or "")
  if args == "" then
    return name
  end
  return name .. " " .. args
end

---@param node table Ledger price node.
---@return string
local function format_price(node)
  local parts = { "P" }
  if node.date and node.date ~= "" then
    table.insert(parts, node.date)
  end
  if node.commodity and node.commodity ~= "" then
    table.insert(parts, node.commodity)
  end
  local amount = format_amount_value(node.amount)
  if amount ~= "" then
    table.insert(parts, amount)
  end
  return table.concat(parts, " ")
end

---@param node table Ledger include node.
---@return string
local function format_include(node)
  return "include " .. (node.target or "")
end

---@param node table Ledger commodity node.
---@return string
local function format_commodity(node)
  local out = { "commodity", node.symbol or "" }
  if node.name and node.name ~= "" then
    table.insert(out, node.name)
  end
  return table.concat(out, " ")
end

---@param node table Ledger account node.
---@return string
local function format_account(node)
  return "account " .. (node.name or "")
end

---@param node table Ledger alias node.
---@return string
local function format_alias(node)
  return "alias " .. (node.from or "") .. " " .. (node.to or "")
end

---@param node table Ledger default commodity node.
---@return string
local function format_default_commodity(node)
  return "D " .. (node.commodity or "")
end

---@param node table Ledger tag block node.
---@return string
local function format_tag_block(node)
  return "tag " .. (node.tag or "")
end

---@param node table Ledger apply block node.
---@return string
local function format_apply_block(node)
  return "apply " .. (node.expr or "")
end

---@param node table Ledger fallback node.
---@return string
local function format_unknown(node)
  if not node.text then
    return ""
  end
  return trim(node.text)
end

---@param children table[]? Child nodes within a block.
---@param out string[]
local function format_block_children(children, out)
  for _, child in ipairs(children or {}) do
    if child.text and trim(child.text) ~= "" then
      table.insert(out, "  " .. trim(child.text))
    end
  end
end

---@param node table Ledger AST node.
---@param out? string[]
---@return string|nil
local function format_node(node, out)
  if node.type == "comment" then
    return normalize_comment(node)
  elseif node.type == "include" then
    return format_include(node)
  elseif node.type == "price" then
    return format_price(node)
  elseif node.type == "default_commodity" then
    return format_default_commodity(node)
  elseif node.type == "commodity" then
    return format_commodity(node)
  elseif node.type == "account" then
    return format_account(node)
  elseif node.type == "alias" then
    return format_alias(node)
  elseif node.type == "tag_block" then
    if out then
      table.insert(out, format_tag_block(node))
      format_block_children(node.children, out)
      return nil
    end
    return format_tag_block(node)
  elseif node.type == "apply_block" then
    if out then
      table.insert(out, format_apply_block(node))
      format_block_children(node.children, out)
      return nil
    end
    return format_apply_block(node)
  elseif node.type == "directive" then
    return format_directive(node)
  else
    return format_unknown(node)
  end
end

---@param posting table Ledger posting node.
---@return LedgerFormatPostingParts
local function format_posting_parts(posting)
  local amount_text
  local quantity
  local commodity
  if posting.amount and posting.amount.quantity and posting.amount.commodity then
    quantity = posting.amount.quantity
    commodity = posting.amount.commodity
    amount_text = quantity .. " " .. commodity
  elseif posting.amount and posting.amount.raw then
    amount_text = posting.amount.raw
  end

  local suffix_parts = {}
  if posting.cost then
    table.insert(suffix_parts, "{" .. format_amount(posting.cost) .. "}")
  end
  if posting.price then
    table.insert(suffix_parts, "@ " .. format_amount(posting.price))
  end

  return {
    amount_text = amount_text,
    quantity = quantity,
    commodity = commodity,
    suffix = table.concat(suffix_parts, " "),
  }
end

---@param postings table[] Posting nodes.
---@return integer
local function posting_widths(postings)
  local max_account = 0
  for _, p in ipairs(postings) do
    local len = text_width(p.account or "")
    if len > max_account then
      max_account = len
    end
  end
  return max_account
end

---@param txn table Ledger transaction node.
---@return string[]
---Format a single transaction into Ledger lines.
---@param txn table Ledger transaction node.
---@return string[]
function M.format_transaction(txn)
  local lines = {}
  local header = txn.date or ""
  if txn.aux_date then
    header = header .. "=" .. txn.aux_date
  end
  if txn.status then
    header = header .. " " .. txn.status
  end
  if txn.code then
    header = header .. " (" .. txn.code .. ")"
  end
  if txn.payee and txn.payee ~= "" then
    header = header .. " " .. txn.payee
  end
  if txn.note and txn.note ~= "" then
    header = header .. " ; " .. txn.note
  end

  table.insert(lines, header)

  local max_account = posting_widths(txn.postings or {})
  local align_col = max_account + 2
  local quantity_space_col = 60

  for _, p in ipairs(txn.postings or {}) do
    local account = p.account or ""
    local parts = format_posting_parts(p)
    if parts.amount_text and parts.amount_text ~= "" then
      local base = "  " .. account
      local line
      if parts.quantity and parts.commodity then
        local pad = math.max(2, (quantity_space_col - 1) - text_width(parts.quantity) - text_width(base))
        line = base .. string.rep(" ", pad) .. parts.quantity .. " " .. parts.commodity
      else
        local pad = math.max(2, align_col - text_width(account))
        line = base .. string.rep(" ", pad) .. parts.amount_text
      end
      if parts.suffix ~= "" then
        line = line .. " " .. parts.suffix
      end
      table.insert(lines, line)
    else
      table.insert(lines, "  " .. account)
    end
  end

  for _, meta in ipairs(txn.meta or {}) do
    local marker = meta.marker or ";"
    table.insert(lines, string.format("  %s %s: %s", marker, meta.key or "", meta.value or ""))
  end

  return lines
end

---@param bufnr? integer
---@param ast? table Ledger AST.
---@return string[] lines
function M.format_buffer(bufnr, ast)
  bufnr = bufnr or 0
  ast = ast or (vim.b[bufnr] and vim.b[bufnr].ledger_ast or nil)
  if not ast then
    return {}
  end
  local bufname = vim.api.nvim_buf_get_name(bufnr)

  local nodes = {}
  for _, node in ipairs(ast.children or {}) do
    if node.file == bufname or bufname == "" then
      table.insert(nodes, node)
    end
  end

  local out = {}
  local last_blank = false
  local last_type
  local i = 1
  while i <= #nodes do
    local node = nodes[i]
    if node.type == "transaction" then
      local run = {}
      if last_type and last_type ~= "transaction" and last_type ~= "comment" and not last_blank then
        table.insert(out, "")
        last_blank = true
      end
      while i <= #nodes and nodes[i].type == "transaction" do
        table.insert(run, nodes[i])
        i = i + 1
      end

      local indexed = {}
      for j, txn in ipairs(run) do
        indexed[j] = { idx = j, txn = txn, date = normalize_date(txn.date), payee = txn.payee or "" }
      end
      table.sort(indexed, function(a, b)
        if a.date ~= b.date then
          return a.date < b.date
        end
        if a.payee ~= b.payee then
          return a.payee < b.payee
        end
        return a.idx < b.idx
      end)

      for j, item in ipairs(indexed) do
        local lines = M.format_transaction(item.txn)
        for _, line in ipairs(lines) do
          table.insert(out, line)
        end
        if j < #indexed then
          table.insert(out, "")
          last_blank = true
        end
      end

      if i <= #nodes and #indexed > 0 then
        table.insert(out, "")
        last_blank = true
      end
      last_type = "transaction"
    else
      if last_type and last_type ~= node.type and last_type ~= "comment" and node.type ~= "comment" and not last_blank then
        table.insert(out, "")
        last_blank = true
      end
      if node.blank_before and node.blank_before > 0 and not last_blank then
        table.insert(out, "")
        last_blank = true
      end
      local rendered = format_node(node, out)
      if rendered and rendered ~= "" then
        table.insert(out, rendered)
        last_blank = false
      end
      last_type = node.type
      i = i + 1
    end
  end

  if #out > 0 and out[#out] == "" then
    table.remove(out, #out)
  end

  return out
end

return M
