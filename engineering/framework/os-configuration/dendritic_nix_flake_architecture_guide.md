# Dendritic Nix Flake Architecture Guide

> **Audience:** AI coding agents and engineers working on Nix-based OS/environment configurations in this repository.
> **Pattern Reference:** [mightyiam/dendritic](https://github.com/mightyiam/dendritic) (built on `flake-parts` and auto-importing).

---

## 1. Core Invariant

**Every `.nix` file under `modules/` is a top-level `flake-parts` module.**

- **Do not** create standalone NixOS, Home Manager, or `nix-darwin` module files that expect `{ pkgs, lib, config, ... }` at the file's root.
- **Do not** use relative `imports = [ ../../foo.nix ];` to wire features together.
- **Do** register lower-level modules into the shared `flake.modules.<class>.<aspect>` registry.

---

## 2. Why This Pattern Is Used

Traditional Nix flake layouts separate files by *layer* (`nixos/`, `home/`, `darwin/`), causing:
1. **`specialArgs` / `extraSpecialArgs` plumbing** to pass `inputs`, helpers, or constants down nested evaluations.
2. **Scattered features**, where a single concern (e.g., audio, SSH) is split across multiple directories and wired manually in `flake.nix`.
3. **`mkEnableOption` bloat**, where modules are imported everywhere and toggled via custom boolean flags.

The dendritic pattern solves these by organizing files by **feature (aspect)** and evaluating every file in the same top-level `flake-parts` scope.

---

## 3. Repository Structure & Entry Point

### `flake.nix`
`flake.nix` stays minimal. It declares `inputs` and auto-imports the entire `modules/` tree using a loader such as `import-tree`:

```nix
{
  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-parts.url = "github:hercules-ci/flake-parts";
    import-tree.url = "github:denful/import-tree";
  };

  outputs = inputs:
    inputs.flake-parts.lib.mkFlake { inherit inputs; } {
      imports = [ (inputs.import-tree ./modules) ];
    };
}
```

### Directory Freedom
Because all files under `modules/` are auto-imported into the top-level evaluation, **directory paths do not carry wiring meaning**. Files may be reorganized for human readability without breaking imports.

---

## 4. Implementation Patterns

### A. Feature Aspects (Multi-Class Modules)
Group configuration by concern rather than by OS layer. A single file can contribute to multiple module classes simultaneously using `flake.modules.<class>.<name>` (`deferredModule` merging):

```nix
# modules/audio.nix
{
  flake.modules.nixos.audio = { ... }: {
    services.pipewire.enable = true;
  };

  flake.modules.homeManager.audio = { pkgs, ... }: {
    home.packages = [ pkgs.pavucontrol ];
  };
}
```

Multiple files may define attributes under the same `<class>.<name>` path (e.g., `flake.modules.nixos.base`); the Nixpkgs module system merges them automatically.

### B. Sharing Values Without `specialArgs`
All files share the same top-level `flake-parts` `config` scope. To share constants, usernames, or helper functions across aspects and hosts:
- Define them as top-level `flake-parts` options/config values.
- Read them directly via the top-level module arguments (`{ config, inputs, ... }:`) and capture them in the nested `flake.modules.*` closures.
- **Avoid** adding `specialArgs` or `extraSpecialArgs` to `nixosSystem`, `darwinSystem`, or `homeManagerConfiguration`.

### C. Host Composition ("Import Means Enable")
Do not gate aspects behind `my.feature.enable = true;`. Hosts compose their configuration by importing only the named aspects they need from `config.flake.modules.<class>`:

```nix
# modules/hosts/workstation.nix
{ inputs, config, ... }: {
  flake.nixosConfigurations.workstation = inputs.nixpkgs.lib.nixosSystem {
    modules = with config.flake.modules.nixos; [
      base
      audio
      # add or remove aspects directly here
    ];
  };
}
```

When parameterization is genuinely required, expose a **factory function** rather than a boolean enable option.

---

## 5. Exceptions & Guardrails for Agents

| Scenario | Rule |
| :--- | :--- |
| **Adding a new feature** | Create a new file under `modules/` (e.g., `modules/<feature>.nix`) defining `flake.modules.<class>.<feature>`. Do **not** touch `flake.nix`. |
| **Adding a host** | Create `modules/hosts/<hostname>.nix` composing aspects from `config.flake.modules.<class>`. |
| **Modifying an existing feature** | Edit the corresponding aspect file, or add a complementary file defining the same `flake.modules.<class>.<name>` path. |
| **Regular `callPackage` derivations** | Exclude from auto-importing using the repo's naming convention (e.g., `*.pkg.nix`) or keep them outside `modules/`. |
| **When NOT to apply** | Simple single-host configs or standalone package flakes where `flake-parts` + `import-tree` adds unnecessary indirection. |

---

## 6. Agent Checklist Before Submitting Changes

- [ ] No new file under `modules/` expects lower-level args (`pkgs`, `home`, `networking`) at the top level.
- [ ] No relative `imports = [ ../... ]` paths were introduced.
- [ ] No `specialArgs` / `extraSpecialArgs` were added for values that belong in top-level `flake-parts` scope.
- [ ] Features are activated by importing `config.flake.modules.<class>.<name>` on the host rather than adding `mkEnableOption` toggles.
- [ ] Pure `callPackage` derivations are excluded from `import-tree` auto-importing.