{
  lib,
  treefmt,
  writeShellApplication,
  actionlint,
  deadnix,
  nixfmt,
  prettier,
  ruff,
  shfmt,
  statix,
}:
treefmt.withConfig {
  runtimeInputs = [
    actionlint
    deadnix
    nixfmt
    prettier
    ruff
    shfmt
  ];
  settings = {
    tree-root-file = "flake.nix";
    formatter = {
      nixfmt = {
        command = "nixfmt";
        includes = [ "*.nix" ];
      };
      deadnix = {
        command = "deadnix";
        options = [ "--edit" ];
        includes = [ "*.nix" ];
      };
      # Statix handles one file per invocation and cannot fix every lint.
      statix = {
        command = lib.getExe (writeShellApplication {
          name = "statix";
          runtimeInputs = [ statix ];
          text = ''
            for file in "$@"; do
              statix fix --config ${./statix.toml} "$file"
              statix check --config ${./statix.toml} "$file"
            done
          '';
        });
        includes = [ "*.nix" ];
      };
      ruff-format = {
        command = "ruff";
        options = [ "format" ];
        includes = [ "*.py" ];
      };
      # The test script fragments use names that only the test driver defines.
      # The driver lints the assembled scripts instead.
      ruff-check = {
        command = "ruff";
        options = [ "check" ];
        includes = [ "*.py" ];
        excludes = [ "tests/lifecycle/*.py" ];
      };
      shfmt = {
        command = "shfmt";
        options = [
          "--write"
          "--indent=2"
          "--case-indent"
        ];
        includes = [ "*.sh" ];
      };
      prettier = {
        command = "prettier";
        options = [ "--write" ];
        includes = [
          "*.md"
          "*.yml"
        ];
      };
      actionlint = {
        command = "actionlint";
        includes = [ ".github/workflows/*.yml" ];
      };
    };
  };
}
