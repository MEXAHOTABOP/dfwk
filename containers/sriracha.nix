{ pkgs, ... }:
{
  # reuse host pkgs so the flake overlay is visible in the container
  nixpkgs.pkgs = pkgs;
  imports = [ ../modules/services/web-apps/sriracha.nix ];

  networking.firewall.allowedTCPPorts = [ 8080 ];

  services.sriracha.enable = true;

  system.stateVersion = "26.11";
}
