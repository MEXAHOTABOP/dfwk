#based on https://raw.githubusercontent.com/NixOS/nixpkgs/master/nixos/modules/services/web-apps/mediawiki.nix

{ config, pkgs, lib, ... }:

let

  inherit (lib) mkDefault mkEnableOption mkForce mkIf mkMerge mkOption;
  inherit (lib) concatStringsSep literalExpression mapAttrsToList optional optionals optionalString types;

  cfg = config.services.dfwk-mediawiki;
  fpm = config.services.phpfpm.pools.dfwk-mediawiki;
  user = "mediawiki";
  group = config.services.httpd.group;
  cacheDir = "/var/cache/mediawiki";
  stateDir = "/var/lib/mediawiki";

  toolsPath = pkgs.symlinkJoin {
    name = "mediawiki-path";
    paths = cfg.path;
  };

  pkg = pkgs.stdenv.mkDerivation rec {
    pname = "dfwk-mediawiki-full";
    version = src.version;
    src = cfg.package;

    installPhase = ''
      mkdir -p $out
      cp -r * $out/

      substituteInPlace $out/share/mediawiki/includes/config-schema.php \
        --replace-fail "/usr/bin/" "${toolsPath}/bin/" \
        --replace-fail "\$path/" "${toolsPath}/bin/"

      # try removing directories before symlinking to allow overwriting any builtin extension or skin
      ${concatStringsSep "\n" (mapAttrsToList (k: v: ''
        rm -rf $out/share/mediawiki/skins/${k}
        ln -s ${v} $out/share/mediawiki/skins/${k}
      '') cfg.skins)}

      ${concatStringsSep "\n" (mapAttrsToList (k: v: ''
        rm -rf $out/share/mediawiki/extensions/${k}
        ln -s ${if v != null then v else "$src/share/mediawiki/extensions/${k}"} $out/share/mediawiki/extensions/${k}
      '') cfg.extensions)}
    '';
  };

  mediawikiScripts = pkgs.runCommand "mediawiki-scripts" {
    nativeBuildInputs = [ pkgs.makeWrapper ];
    preferLocalBuild = true;
  } ''
    mkdir -p $out/bin
    makeWrapper ${cfg.php}/bin/php $out/bin/mediawiki-maintenance \
      --set MEDIAWIKI_CONFIG ${mediawikiConfig} \
      --add-flags ${pkg}/share/mediawiki/maintenance/run.php

    for i in changePassword createAndPromote deleteUserEmail renameUser resetUserEmail userOptions edit nukePage update importDump run; do
      script="$out/bin/mediawiki-$i"
    cat <<'EOF' >"$script"
    #!${pkgs.runtimeShell}
    become=(exec)
    if [[ "$(id -u)" != ${user} ]]; then
      become=(exec /run/wrappers/bin/sudo -u ${user} --)
    fi
    "${"$"}{become[@]}" ${placeholder "out"}/bin/mediawiki-maintenance \
    EOF
      if [[ "$i" != "run" ]]; then
        echo "  ${pkg}/share/mediawiki/maintenance/$i.php \"\$@\"" >>"$script"
      else
        echo "  ${pkg}/share/mediawiki/maintenance/\$1.php \"\''${@:2}\"" >>"$script"
      fi
      chmod +x "$script"
    done
  '';

  mediawikiConfig = pkgs.writeTextFile {
    name = "LocalSettings.php";
    checkPhase = ''
      ${cfg.php}/bin/php --syntax-check "$target"
    '';
    text = ''
    <?php
      # Protect against web entry
      if ( !defined( 'MEDIAWIKI' ) ) {
        exit;
      }

      $wgSitename = "${cfg.name}";
      $wgMetaNamespace = "${cfg.wgMetaNamespace}";
      $wgDefaultSkin = "${cfg.wgDefaultSkin}";

      ## The URL base path to the directory containing the wiki;
      ## defaults for all runtime URL paths are based off of this.
      ## For more information on customizing the URLs
      ## (like /w/index.php/Page_title to /wiki/Page_title) please see:
      ## https://www.mediawiki.org/wiki/Manual:Short_URL
      $wgScriptPath = "";

      ## The protocol and server name to use in fully-qualified URLs
      $wgServer = "${cfg.wgServer}";

      ## The URL path to static resources (images, scripts, etc.)
      $wgResourceBasePath = $wgScriptPath;

      ## The URL path to the logo.  Make sure you change this from the default,
      ## or else you'll overwrite your logo when you upgrade!
      $wgLogo = "${cfg.uploadsDir}/logo.png";

      ## UPO means: this is also a user preference option

      $wgEnableEmail = true;
      $wgEnableUserEmail = true; # UPO

      $wgEmergencyContact = "${if cfg.virtualHost.adminAddr != null then cfg.virtualHost.adminAddr else config.services.httpd.adminAddr}";
      $wgPasswordSender = "${cfg.wgPasswordSender}";

      ${optionalString (cfg.smtp.enable) ''
        $wgSMTP = [
          "host" => "${cfg.smtp.host}",
          "IDHost" => "${cfg.smtp.idHost}",
          "port" => ${toString cfg.smtp.port},
          ${if cfg.smtp.auth then ''
            "auth" => true,
            "username" => "${cfg.smtp.login}",
            "password" => "${cfg.smtp.password}"
          ''
          else ''
          "auth" => false
          ''}
        ];
       ''}

      $wgEnotifUserTalk = false; # UPO
      $wgEnotifWatchlist = false; # UPO
      $wgEmailAuthentication = true;

      ## Database settings
      $wgDBtype = "${cfg.database.type}";
      $wgDBserver = "${cfg.database.host}:${if cfg.database.socket != null then cfg.database.socket else toString cfg.database.port}";
      $wgDBname = "${cfg.database.name}";
      $wgDBuser = "${cfg.database.user}";
      ${optionalString (cfg.database.passwordFile != null) "$wgDBpassword = file_get_contents(\"${cfg.database.passwordFile}\");"}

      ${optionalString (cfg.database.type == "mysql" && cfg.database.tablePrefix != null) ''
        # MySQL specific settings
        $wgDBprefix = "${cfg.database.tablePrefix}";
      ''}

      ${optionalString (cfg.database.type == "mysql") ''
        # MySQL table options to use during installation or update
        $wgDBTableOptions = "ENGINE=InnoDB, DEFAULT CHARSET=binary";
      ''}

      ## Shared memory settings
      $wgMainCacheType = ${cfg.wgMainCacheType};
      $wgSessionCacheType = ${cfg.wgSessionCacheType};
      $wgMemCachedServers = [];

      ${optionalString (cfg.uploadsDir != null) ''
        $wgEnableUploads = true;
        $wgUploadDirectory = "${cfg.uploadsDir}";
      ''}

      $wgUseImageMagick = true;
      $wgFileExtensions[] = "svg";



      # InstantCommons allows wiki to use images from https://commons.wikimedia.org
      $wgUseInstantCommons = false;

      # Periodically send a pingback to https://www.mediawiki.org/ with basic data
      # about this MediaWiki instance. The Wikimedia Foundation shares this data
      # with MediaWiki developers to help guide future development efforts.
      $wgPingback = false;

      ## Set $wgCacheDirectory to a writable directory on the web server
      ## to make your wiki go slightly faster. The directory should not
      ## be publically accessible from the web.
      $wgCacheDirectory = "${cacheDir}";

      # Site language code, should be one of the list in ./languages/data/Names.php
      $wgLanguageCode = "${cfg.wgLanguageCode}";

      $wgSecretKey = file_get_contents("/secrets/SecretKey");

      # Changing this will log out all existing sessions.
      $wgAuthenticationTokenVersion = "";

      ## For attaching licensing metadata to pages, and displaying an
      ## appropriate copyright notice / icon. GNU Free Documentation
      ## License and Creative Commons licenses are supported so far.
      $wgRightsPage = ""; # Set to the title of a wiki page that describes your license/copyright
      $wgRightsUrl = "";
      $wgRightsText = "";
      $wgRightsIcon = "";

      # Enabled skins.
      ${concatStringsSep "\n" (mapAttrsToList (k: v: "wfLoadSkin('${k}');") cfg.skins)}

      # Enabled extensions.
      ${concatStringsSep "\n" (mapAttrsToList (k: v: "wfLoadExtension('${k}');") cfg.extensions)}


      # End of automatically generated settings.
      # Add more configuration options below.

      ${cfg.extraConfig}
    '';
  };

in
{
  # interface
  options = {
    services.dfwk-mediawiki = {

      enable = mkEnableOption "MediaWiki";

      package = mkOption {
        type = types.package;
        default = pkgs.mediawiki;
        defaultText = literalExpression "pkgs.mediawiki";
        description = "Which MediaWiki package to use.";
      };

      php = mkOption {
        type = types.package;
        default = pkgs.php;
        defaultText = literalExpression "pkgs.php";
        description = "Which php package to use.";
      };

      name = mkOption {
        type = types.str;
        default = "Dwarf Fortress Wiki";
        example = "Foobar Wiki";
        description = "Name of the wiki.";
      };

      wgServer = mkOption {
        type = types.str;
        default = "https://dfwk.ru";
        description = "wgServer used on wiki.";
      };

      wgMainCacheType = mkOption {
        type = types.str;
        default = "CACHE_NONE";
        example = "CACHE_ACCEL";
        description = "wgMainCacheType used on wiki.";
      };

      wgSessionCacheType = mkOption {
        type = types.str;
        default = "CACHE_ANYTHING";
        example = "CACHE_DB";
        description = "wgSessionCacheType used on wiki must be persistant storage.";
      };

      wgPasswordSender = mkOption {
        type = types.str;
        default = "noreply@dfwk.ru";
        description = "wgPasswordSender used on wiki.";
      };

      wgDefaultSkin = mkOption {
        type = types.str;
        default = "monobook";
        description = "wgDefaultSkin used on wiki.";
      };

      wgMetaNamespace = mkOption {
        type = types.str;
        default = "Dwarf_Fortress_Wiki";
        description = "wgMetaNamespace used on wiki.";
      };

      wgLanguageCode = mkOption {
        type = types.str;
        default = "ru";
        description = "wgLanguageCode used on wiki.";
      };

      uploadsDir = mkOption {
        type = types.nullOr types.path;
        default = "${stateDir}/uploads";
        description = ''
          This directory is used for uploads of pictures. The directory passed here is automatically
          created and permissions adjusted as required.
        '';
      };

      path = mkOption {
        type = types.listOf types.package;
        defaultText = literalExpression "with pkgs; [ diffutils imagemagick ]";
        example = literalExpression "with pkgs; [ librsvg ]";
        description = "Extra packages to add to the PATH of phpfpm-pool.";
      };

      skins = mkOption {
        default = {};
        type = types.attrsOf types.path;
        description = ''
          Attribute set of paths whose content is copied to the <filename>skins</filename>
          subdirectory of the MediaWiki installation in addition to the default skins.
        '';
      };

      extensions = mkOption {
        default = {};
        type = types.attrsOf (types.nullOr types.path);
        description = ''
          Attribute set of paths whose content is copied to the <filename>extensions</filename>
          subdirectory of the MediaWiki installation and enabled in configuration.

          Use <literal>null</literal> instead of path to enable extensions that are part of MediaWiki.
        '';
        example = literalExpression ''
          {
            Matomo = pkgs.fetchzip {
              url = "https://github.com/DaSchTour/matomo-mediawiki-extension/archive/v4.0.1.tar.gz";
              sha256 = "0g5rd3zp0avwlmqagc59cg9bbkn3r7wx7p6yr80s644mj6dlvs1b";
            };
            ParserFunctions = null;
          }
        '';
      };

      smtp = {
        enable = mkOption {
          type = types.bool;
          default = false;
          description = "enable smtp.";
        };

        host = mkOption {
          type = types.str;
          default = "192.168.250.1";
          description = "smtp host address.";
        };

        port = mkOption {
          type = types.port;
          default = 25;
          description = "smtp host port.";
        };

        idHost = mkOption {
          type = types.str;
          default = "dfwk.ru";
          description = "email domain.";
        };

        auth = mkOption {
          type = types.bool;
          default = false;
          description = "smtp require auth?";
        };

        login = mkOption {
          type = types.str;
          default = "login";
          description = "email login.";
        };

        password = mkOption {
          type = types.str;
          default = "password";
          description = "email password.";
        };
      };

      database = {
        type = mkOption {
          type = types.enum [ "mysql" "postgres" "sqlite" "mssql" "oracle" ];
          default = "mysql";
          description = "Database engine to use. MySQL/MariaDB is the database of choice by MediaWiki developers.";
        };

        host = mkOption {
          type = types.str;
          default = "localhost";
          description = "Database host address.";
        };

        port = mkOption {
          type = types.port;
          default = 3306;
          description = "Database host port.";
        };

        name = mkOption {
          type = types.str;
          default = "mediawiki";
          description = "Database name.";
        };

        user = mkOption {
          type = types.str;
          default = "mediawiki";
          description = "Database user.";
        };

        passwordFile = mkOption {
          type = types.nullOr types.path;
          default = null;
          example = "/run/keys/mediawiki-dbpassword";
          description = ''
            A file containing the password corresponding to
            <option>database.user</option>.
          '';
        };

        tablePrefix = mkOption {
          type = types.nullOr types.str;
          default = null;
          description = ''
            If you only have access to a single database and wish to install more than
            one version of MediaWiki, or have other applications that also use the
            database, you can give the table names a unique prefix to stop any naming
            conflicts or confusion.
            See <link xlink:href="https://www.mediawiki.org/wiki/Manual:$wgDBprefix"/>.
          '';
        };

        socket = mkOption {
          type = types.nullOr types.path;
          default = null;
          defaultText = literalExpression "/run/mysqld/mysqld.sock";
          description = "Path to the unix socket file to use for authentication.";
        };
      };

      virtualHost = mkOption {
        type = types.submodule ({
          options = {
             hostName = mkOption {
                type = types.str;
                default = "examp.le";
                description = "Canonical hostname for the server.";
              };

             adminAddr = mkOption {
              type = types.nullOr types.str;
              default = null;
              example = "admin@example.org";
              description = "E-mail address of the server administrator.";
             };
          };
        });
        example = literalExpression ''
          {
            hostName = "mediawiki.example.org";
            adminAddr = "webmaster@example.org";
          }
        '';
        description = ''
        stub to make evalution pure without have all staff from apache
          Apache configuration can be done by adapting <option>services.httpd.virtualHosts</option>.
          See <xref linkend="opt-services.httpd.virtualHosts"/> for further information.
        '';
      };

      poolConfig = mkOption {
        type = with types; attrsOf (oneOf [ str int bool ]);
        default = {
          "pm" = "dynamic";
          "pm.max_children" = 32;
          "pm.start_servers" = 2;
          "pm.min_spare_servers" = 2;
          "pm.max_spare_servers" = 4;
          "pm.max_requests" = 500;
        };
        description = ''
          Options for the MediaWiki PHP pool. See the documentation on <literal>php-fpm.conf</literal>
          for details on configuration directives.
        '';
      };

      extraConfig = mkOption {
        type = types.lines;
        description = ''
          Any additional text to be appended to MediaWiki's
          LocalSettings.php configuration file. For configuration
          settings, see <link xlink:href="https://www.mediawiki.org/wiki/Manual:Configuration_settings"/>.
        '';
        default = "";
        example = ''
          $wgEnableEmail = false;
        '';
      };

    };
  };

  # implementation
  config = mkIf cfg.enable {

    services.dfwk-mediawiki.path = with pkgs; [
      diffutils
      imagemagick
    ];
    services.dfwk-mediawiki.skins = {
      MonoBook = "${cfg.package}/share/mediawiki/skins/MonoBook";
      Timeless = "${cfg.package}/share/mediawiki/skins/Timeless";
      Vector = "${cfg.package}/share/mediawiki/skins/Vector";
    };


    services.phpfpm.pools.dfwk-mediawiki = {
      inherit user group;
      phpEnv.MEDIAWIKI_CONFIG = "${mediawikiConfig}";
      settings = {
        "listen.owner" = config.services.httpd.user;
        "listen.group" = config.services.httpd.group;
      } // cfg.poolConfig;
    };

    services.httpd = {
      enable = true;
      extraModules = [ "proxy_fcgi" "remoteip" ];
      virtualHosts.${cfg.virtualHost.hostName} = mkMerge [ cfg.virtualHost {
        documentRoot = mkForce "${pkg}/share/mediawiki";
        extraConfig = ''
          RemoteIPHeader X-Forwarded-For
          <Directory "${pkg}/share/mediawiki">
            <FilesMatch "\.php$">
              <If "-f %{REQUEST_FILENAME}">
                SetHandler "proxy:unix:${fpm.socket}|fcgi://localhost/"
              </If>
            </FilesMatch>

            Require all granted
            DirectoryIndex index.php
            AllowOverride All
            Options -Indexes
          </Directory>
        '' + optionalString (cfg.uploadsDir != null) ''
          Alias "/images" "${cfg.uploadsDir}"
          <Directory "${cfg.uploadsDir}">
            Require all granted
            Options -Indexes
          </Directory>
        '';
      } ];
    };

    systemd.tmpfiles.rules = [
      "d '${stateDir}' 0750 ${user} ${group} - -"
      "d '${cacheDir}' 0750 ${user} ${group} - -"
    ] ++ optionals (cfg.uploadsDir != null) [
      "d '${cfg.uploadsDir}' 0755 ${user} ${group} - -"
      "Z '${cfg.uploadsDir}' 0755 ${user} ${group} - -"
    ];

    systemd.services.mediawiki-init = {
      wantedBy = [ "multi-user.target" ];
      before = [ "phpfpm-dfwk-mediawiki.service" ];
      script = ''
        ${cfg.php}/bin/php ${pkg}/share/mediawiki/maintenance/update.php --conf ${mediawikiConfig} --quick --skip-external-dependencies
      '';

      serviceConfig = {
        Type = "oneshot";
        User = user;
        Group = group;
        PrivateTmp = true;
      };
    };
    users.users.${user} = {
      group = group;
      isSystemUser = true;
    };

    environment.systemPackages = [ mediawikiScripts ];
  };
}
