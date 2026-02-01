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
      in
      {
        packages.default = pkgs.vimUtils.buildVimPlugin {
          pname = "ledger.nvim";
          version = "1.0.0";
          src = self;
        };
      });
}
