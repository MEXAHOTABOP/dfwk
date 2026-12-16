{ config, lib, pkgs, ... }:

let
  inherit (lib) mkEnableOption mkIf mkOption types;

  cfg = config.services.sriracha;

  user = "schuck";
  uid = 1012; # must match the host user created in configuration.nix
  dataDir = "/data";
  configFile = "${dataDir}/config.yml";
  rootDir = "${dataDir}/public";
in
{
  options.services.sriracha = {
    enable = mkEnableOption "Sriracha imageboard and forum server";

    package = mkOption {
      type = types.package;
      default = pkgs.sriracha;
      description = "Sriracha package (binary plus share/sriracha/static).";
    };
  };

  config = mkIf cfg.enable {
    users.groups.${user} = { };
    users.users.${user} = {
      inherit uid;
      group = user;
      isSystemUser = true;
    };

    systemd.services.sriracha = {
      description = "Sriracha imageboard and forum server";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      startLimitIntervalSec = 0;

      # thumbnails for webp/tiff/video, metadata stripping, animated GIFs.
      path = with pkgs; [ ffmpeg exiftool imagemagick ];

      serviceConfig = {
        Type = "simple";
        User = user;
        Group = user;
        # The server refuses to start unless ./static exists in its cwd.
        WorkingDirectory = "${cfg.package}/share/sriracha";
        ExecStart = "${cfg.package}/bin/sriracha --config ${configFile}";
        ExecReload = "${pkgs.coreutils}/bin/kill -HUP $MAINPID";
        Restart = "always";
        RestartSec = "2s";
        RestartSteps = 7;
        RestartMaxDelaySec = "1min";
        TimeoutStopSec = "300";

        NoNewPrivileges = true;
        PrivateTmp = true;
        PrivateDevices = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        ProtectProc = "invisible";
        ReadWritePaths = [ rootDir ];
        RestrictAddressFamilies = [ "AF_INET" "AF_INET6" "AF_UNIX" ];
        RestrictNamespaces = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
      };
    };
  };
}
