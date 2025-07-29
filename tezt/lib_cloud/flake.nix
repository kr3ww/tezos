{
  description = "Tezt‑cloud (dev‑shell + Docker image)";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs?ref=nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachDefaultSystem (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};

        # ---- Docker image -----------------------------------------------
        dockerImage = pkgs.dockerTools.buildImageWithDockerfile {
          name = "tezt-cloud";
          tag = "latest";
          context = ./.;
          dockerFile = ./dockerfiles/debian.Dockerfile;

          buildArgs = {
            SSH_PUBLIC_KEY = builtins.readFile ./id_ed25519.pub;
            ZCASH_PARAMS_PATH = "./zcash-params"; # path inside ctx
            DAL_TRUSTED_SETUP_PATH = "./dal-trusted-setup"; # "
            BINARIES_DESTINATION_PATH = "/usr/local/bin";
          };
        };

      in {
        packages.dockerImage = dockerImage; # nix build .#dockerImage
        defaultPackage = dockerImage;

        devShells.default = import ./shell.nix { inherit pkgs; };
      });
}
