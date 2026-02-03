{
  description = "ledger.nvim Neovim plugin";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = import nixpkgs { inherit system; };

        ledger-nvim = pkgs.vimUtils.buildVimPlugin {
          name = "ledger.nvim";
          version = "1.0.0";
          src = self;
        };

        neovim = plugins: setup:
          pkgs.neovim.override {
            configure = {
              customRC = ''
                se nu rnu
                lua <<EOF
                require'ledger'.setup()
                ${setup}
                vim.schedule(function()
                  vim.cmd [[se ft=ledger]]
                end)
                require("catppuccin").setup()
                vim.cmd [[colorscheme catppuccin]]
                EOF
              '';
              packages.all = {
                start = [ ledger-nvim pkgs.vimPlugins.catppuccin-nvim ] ++ plugins;
              };
            };
          };

        neovim-snacks = neovim [ pkgs.vimPlugins.snacks-nvim ] "require'snacks'.setup({picker={enabled=true,layout={preset='telescope'}}})";
        neovim-telescope = neovim [ pkgs.vimPlugins.telescope-nvim ] "require'telescope'.setup()";
        neovim-mini = neovim [ pkgs.vimPlugins.mini-nvim ] "require'mini.pick'.setup()";
      in
      {
        packages.default = ledger-nvim;

        apps.nvim-snacks = { type = "app"; program = "${neovim-snacks}/bin/nvim"; };
        apps.nvim-telescope = { type = "app"; program = "${neovim-telescope}/bin/nvim"; };
        apps.nvim-mini = { type = "app"; program = "${neovim-mini}/bin/nvim"; };
      });
}
