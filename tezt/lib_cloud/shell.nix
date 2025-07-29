{ pkgs ? import <nixpkgs> { config.allowUnfree = true; } }:

pkgs.mkShell {
  packages = with pkgs; [ google-cloud-sdk terraform docker docker-buildx ];
  shellHook = ''
    echo "entering tezt cloud shell!"
  '';
}
