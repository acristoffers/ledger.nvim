# ledger.nvim

A Lua-first Ledger CLI helper for Neovim. It provides:

- A best-effort Ledger parser with a documented AST
- Deterministic formatting
- AST viewer (S-expression)
- Transaction selection helpers
- Daily change/total reporting
- Quick entry creation from history

This plugin is intended for Ledger-style files (e.g., `*.ledger`, `*.ldg`).

## Installation

### lazy.nvim

```lua
{
  "acristoffers/ledger.nvim",
  config = function()
    require("ledger").setup({
      patterns = { "*.ledger", "*.ldg" },
      bank_accounts = {
        "Bank:Checking:Revolut",
        "Bank:Checking:Wise",
      },
    })
  end,
}
```

### packer.nvim

```lua
use({
  "acristoffers/ledger.nvim",
  config = function()
    require("ledger").setup({
      patterns = { "*.ledger", "*.ldg" },
      bank_accounts = {
        "Bank:Checking:Revolut",
        "Bank:Checking:Wise",
      },
    })
  end,
})
```

### vim-plug

```vim
Plug 'acristoffers/ledger.nvim'

lua << EOF
require("ledger").setup({
  patterns = { "*.ledger", "*.ldg" },
  bank_accounts = {
    "Bank:Checking:Revolut",
    "Bank:Checking:Wise",
  },
})
EOF
```

### Nix (flake)

```nix
{
  inputs.ledger-nvim.url = "github:acristoffers/ledger.nvim";

  outputs = { self, nixpkgs, ledger-nvim }:
    let
      system = "x86_64-linux";
      pkgs = import nixpkgs { inherit system; };
    in {
      packages.${system}.ledger-nvim = ledger-nvim.packages.${system}.default;
    };
}
```

## Configuration

```lua
require("ledger").setup({
  -- File patterns to parse automatically on BufRead/BufWrite/InsertLeave
  patterns = { "*.ledger", "*.ldg" },

  -- List of bank accounts used for daily changes/totals
  bank_accounts = {
    "Bank:Checking:BNP",
    "Bank:Checking:NuBank",
    "Bank:Checking:Revolut",
    "Bank:Checking:Wise",
  },
})
```

## Commands

- `:LedgerShowAST` — Open a right-side panel with an S-expression view of the AST (current buffer only).
- `:LedgerFormat` — Format and rewrite the current buffer.
- `:LedgerSelectDate [date]` — Select all transactions for a date. If no date, uses the date under the cursor.
- `:LedgerSelectPayee` — Select the payee under the cursor (transaction header).
- `:LedgerSelectAmount` — Select the amount number under the cursor line, or first amount in the transaction.
- `:LedgerReport [date]` — Show a floating markdown report for a date. If no date, uses the cursor transaction date.
- `:LedgerAddEntry` — Prompt for date + payee, then copy a matching past transaction (picker) or the most recent one.

## Lua API

All functions live in `require("ledger")`.

### setup(opts)

```lua
---@class LedgerNvimOpts
---@field patterns? string[]
---@field bank_accounts? string[]

require("ledger").setup({
  patterns = { "*.ledger", "*.ldg" },
  bank_accounts = { "Bank:Checking:Revolut" },
})
```

### parse_buffer(bufnr?) -> ast

Parse the current buffer and cache the AST in `vim.b[bufnr].ledger_ast`.

### show_ast(bufnr?)

Show the AST for the current buffer in a right-side split (S-expression).

### format_buffer(bufnr?) -> string[]

Return formatted lines without modifying the buffer.

### format_buffer_inplace(bufnr?)

Format and rewrite the current buffer.

### select_transactions_by_date(date, bufnr?)

Select all transactions for a date.

### select_transactions_command(date?, bufnr?)

Command helper; uses cursor date when no date is provided.

### select_payee_at_cursor(bufnr?)

Select the payee of the transaction under the cursor.

### select_amount_at_cursor(bufnr?)

Select the amount number on the cursor line or the first amount in the transaction.

### daily_changes_by_date(date, bufnr?) -> map

Return per-account deltas for the day (filtered to `bank_accounts`).

### bank_totals_by_date(date, bufnr?) -> map

Return per-account totals up to and including the date.

### show_daily_report(date, bufnr?)

Open a floating markdown report for that date.

### report_command(date?, bufnr?)

Command helper; uses cursor date when no date is provided.

### add_entry_from_history(bufnr?)

Prompt for date and payee, then copy a matching past transaction (picker) or the most recent one.

## Dependencies

Picker support (one of):

- snacks.nvim (preferred)
- telescope.nvim
- mini.pick

`vim.ui.input` is used for prompts.

## License

Mozilla Public License 2.0 (see `LICENSE`).
