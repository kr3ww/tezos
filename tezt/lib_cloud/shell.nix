{ pkgs ? import <nixpkgs> { } }:
pkgs.mkShell {
  packages = with pkgs; [ google-cloud-sdk ];
  shellHook = ''
    echo "entering tezt cloud shell!"
  '';
}
