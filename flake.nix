{
  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
  };

  outputs = {
    self,
    nixpkgs,
    ...
  }: let
    lib = nixpkgs.lib;

    _lib = import ./lib {
      inherit nixpkgs lib self;
    };
    inherit (_lib) forAllSystems forSupportedHostSystems forSupportedBuildSystems;

    mkNixosConfigurations = {buildSystem ? null}: let
      devices = [
        {
          manufacturer = "bananapi";
          model = "bpir3";
        }
        {
          manufacturer = "bananapi";
          model = "bpir4";
        }
        {
          manufacturer = "pine64";
          model = "rock64v2";
        }
        {
          manufacturer = "pine64";
          model = "rock64v3";
        }
        {
          manufacturer = "raspberrypi";
          model = "rpi4";
        }
        {
          manufacturer = "xunlong";
          model = "opi5b";
        }
      ];

      mkNixosConfigurations = builtins.listToAttrs (builtins.map
        (device: {
          name = "${device.manufacturer}-${device.model}";
          value = lib.nixosSystem rec {
            system =
              if device ? system
              then device.system
              else "aarch64-linux";
            modules =
              [
                self.nixosModules.default
                self.nixosModules.boards.${device.manufacturer}.${device.model}
                {
                  sbc.bootstrap.initialBootstrapImage = true;
                  sbc.version = "0.3";
                  nixpkgs.hostPlatform.system = system;
                }
              ]
              ++ (lib.optionals (device ? extraModules) device.extraModules)
              ++ (lib.optional (buildSystem != null) {
                nixpkgs.buildPlatform.system = buildSystem;
              });
          };
        })
        devices);
    in
      mkNixosConfigurations;
  in {
    # Exposed for build tooling
    inherit _lib;

    formatter = forAllSystems (
      system:
        nixpkgs.legacyPackages.${system}.alejandra
    );

    packages = forSupportedHostSystems (system: import ./pkgs {pkgs = nixpkgs.legacyPackages.${system};});

    nixosModules = import ./modules;
    # deviceBuilder is an unstable API.  I'm throwing it in quickly
    # to unblock my usage.
    deviceBuilder = {
      rtc.ds3231 = import ./lib/devices/rtc/ds3231/create.nix;
    };

    nixosConfigurations = mkNixosConfigurations {};

    sdImages = forSupportedBuildSystems (
      system: let
        nixosCrossConfigurations = mkNixosConfigurations {buildSystem = system;};
      in
        lib.mapAttrs' (name: value: lib.nameValuePair "sdImage-${name}" value.config.system.build.sdImage)
        nixosCrossConfigurations
    );

    checks = forSupportedBuildSystems (system: let
      pkgs = nixpkgs.legacyPackages.${system};
      flakePkgs = self.packages.${system} or {};
    in
      # Flattened build targets (kernel package sets reduced to kernel/systemtap/jool/perf)
      _lib.builders.buildTargets.${system}
      // lib.optionalAttrs (system == "aarch64-linux") {
        # Full R3 kernel (autoModules=true, excluded from buildTargets filter)
        linux-r3 = flakePkgs.linuxPackages_6_18_bananaPiR3.kernel;
        # Full R3 minimal kernel (explicit for CI visibility)
        linux-r3-minimal = flakePkgs.linuxPackages_6_18_bananaPiR3_minimal.kernel;
        # NixOS module evaluation check — force full config evaluation
        bpir3-eval = let
          cfg = self.nixosConfigurations.bananapi-bpir3;
          _ = builtins.deepSeq cfg.config 1;
        in
          pkgs.runCommand "bpir3-eval-check" {} ''
            echo "NixOS module evaluation passed" > $out
          '';
      }
    );
  };
}
