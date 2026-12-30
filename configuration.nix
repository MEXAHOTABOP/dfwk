{ system, config, pkgs, lib, ... }:
{
  boot = {
    isContainer = true;
    isNspawnContainer = true;
    loader.initScript.enable = true;
    kernel.sysctl."net.ipv4.ip_nonlocal_bind" = 1;
  };

  time.timeZone = "Europe/Moscow";

  networking = {
    nameservers = [ "1.1.1.1" "8.8.8.8" ];
    firewall.allowedTCPPorts = [ 25 80 443 3122 3306 ];
    firewall.interfaces."ve-wiki".allowedTCPPorts = [ 1080 ];
  };

  users.users.deploy = {
    isNormalUser = true;
    extraGroups = [ "wheel" "sudo" ];
    uid = 1010;
    openssh.authorizedKeys.keys = [
      # deploy key
      "ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABgQDHD8SGPvEMa8ZD4zpWSst1uWRXIFeYsWeFJyakTh88WjM4kSupD6X1gIwTtL/lk/VWDG0seTZUCyl94x0QjzxzGlLBnDu6aY+vp8VdRv8EWV+h3KkP1XSJjwMuE6yLK6Oilef4rFFXfOxo0LT7cRHBvkvR1yjgzvS49xVeNsQOsSOEtRjWdH1Gusq0FWuWuVx2tOzd71MGt62FQJ3wSonn5WbxcwUTRu+TUUWPvmGrvsg3I8IAWtR4swn0T/6dxx7y0wcwdu/a38kdUCcggKcJdwrtD1eeY3UminWDCFSTJ0a3pu05OOGxvD12eHECZiv4ABk7bf3L7mkt9XQ1qZuQLvUlJFqslIorqIcRWamp0W5dRkrH8UYZlVKkr+aRvFcYFePtz5ClDqKHbA6iVDuQe7RgL+oPBKwq++zw1t0M2Wkjuf1JsbV5rbyW5QxHqwrSmOo2h6mkEJg4D1tdHndlGKCHSMLZGm8thIAZkQVM4r1kjeNB7YnY1yDM3dfDk6s="
    ];
  };

  # uid must match the container's schuck user (modules/services/web-apps/sriracha.nix)
  users.groups.schuck = { };
  users.users.schuck = {
    uid = 1012;
    group = "schuck";
    isSystemUser = true;
  };

  systemd.tmpfiles.rules = [
    # 0711: nginx must traverse; config.yml stays 0600.
    "d /sites/schuck 0711 schuck schuck - -"
    "d /sites/schuck/public 0755 schuck schuck - -"
  ];

  # uid must match the container's dfst user (modules/services/web-apps/dfst.nix)
  users.groups.dfst = { };
  users.users.dfst = {
    uid = 1011;
    group = "dfst";
    isSystemUser = true;
  };

  security = {
    sudo = {
      enable = true;
      extraRules = [{
        groups = [ "wheel" ];
          commands = [{
            command = "ALL";
            options = [ "NOPASSWD" ];
          }];
      }];
    };

    acme = {
      acceptTerms = true;
      defaults.email = "igoreklim@gmail.com";
    };
  };


  services = {
    openssh = {
      enable = true;
      settings = {
        PermitRootLogin = "no";
      };
      ports = [ 3122 ];
    };
    
    postgresql = {
      enable = true;
      ensureUsers = [
        { name = "dfst"; ensureDBOwnership = true; }
        { name = "schuck"; ensureDBOwnership = true; }
      ];
      ensureDatabases = [ "dfst" "schuck" ];
    };

    umami = {
      enable = true;
      settings = {
        APP_SECRET_FILE = "/sites/umami_app_secret";
        BASE_PATH = "/statistics";
        CLIENT_IP_HEADER = "x-real-ip";
        SKIP_LOCATION_HEADERS = "1";
        DISABLE_TELEMETRY = true;
      };
    };

    mysql = {
      enable = true;
      package = pkgs.mariadb;
      dataDir = "/sites/mysql";
      settings.mysqld.bind-address = "192.168.250.1";
    };

    postfix = {
      enable = true;
      enableSubmission = true;
      settings.main = {
        myhostname = "dfwk.ru";
        mydomain = "dfwk.ru";
        relay_domains = [ "dfwk.ru" ];
        # list: append new container IPs, never concat a string
        mynetworks = [ "192.168.250.2/32" "192.168.250.4/32" "192.168.250.5/32" ];
      };
    };

    nginx = {
      enable = true;
      logError = "stderr error";
      package = pkgs.openresty;
      recommendedTlsSettings = true;
      recommendedOptimisation = true;
      recommendedGzipSettings = true;
      recommendedProxySettings = true;

      proxyCachePath.pagecache = {
        enable = true;
        keysZoneName = "pagecache";
        keysZoneSize = "32m";
        inactive = "2d";
      };

      commonHttpConfig = ''
        resolver local=on ipv6=off;
        include ${pkgs.cs-openresty-bouncer}/openresty/crowdsec_openresty.conf;

        types {
          application/x-7z-compressed 7z;
          audio/webm weba;
        }

        map $uri $sriracha_cache {
          default                      "public, no-cache";
          "~^/banner/"                 "public, max-age=300";
          "~^/captcha/"                "public, max-age=1209600, immutable";
          "~^/[^/]+/(?:src|thumb)/"    "public, max-age=1209600, immutable";
          "~^/static/"                 "public, max-age=3600";
        }

        map $http_cookie        $pagecache_has_cookie { ""      0; default 1; }
        map $is_args            $pagecache_has_args   { ""      0; default 1; }
        map $http_authorization $pagecache_has_auth   { ""      0; default 1; }
        map $uri                $pagecache_bad_uri {
          default 0;
          "~*(*UTF8)^/(special|служебная):"          1;
          "~*^/(api|rest|img_auth|thumb|edit)\.php"  1;
        }
        # cache only: GET, no cookie, no query string, no auth, not a special/api path
        map "$pagecache_has_cookie$pagecache_has_args$pagecache_has_auth$pagecache_bad_uri" $pagecache_skip {
          "0000" 0;
          default 1;
        }
        map $pagecache_skip $pagecache_accept_language {
          0       "ru";
          default $http_accept_language;
        }
      '';
      virtualHosts = let
        pageCacheCommon = key: ''
          proxy_cache pagecache;
          proxy_cache_key "${key}";
          proxy_cache_lock on;
          proxy_cache_lock_age 5s;
          proxy_cache_lock_timeout 10s;
          proxy_cache_use_stale error timeout updating http_500 http_502 http_503 http_504;
          proxy_cache_background_update on;
        '';

        srirachaLocations = let
          robotsTxt = pkgs.writeText "chuck-robots.txt" ''
            User-agent: *
            Disallow: /sriracha
          '';
        in {
          "= /robots.txt" = {
            alias = "${robotsTxt}";
            extraConfig = "default_type text/plain;";
          };
          "= /" = {
            return = "302 /df/";
          };
          "^~ /sriracha" = {
            proxyPass = "http://192.168.250.6:8080";
            extraConfig = ''
              proxy_http_version 2;
              client_max_body_size 10m;
            '';
          };
          "/static/" = {
            alias = "${pkgs.sriracha}/share/sriracha/static/";
            extraConfig = "add_header Cache-Control $sriracha_cache;";
          };
          "/" = {
            root = "/sites/schuck/public";
            tryFiles = "$uri $uri/index.html =404";
            extraConfig = "add_header Cache-Control $sriracha_cache;";
          };
        };
      in {
        "dfwk.ru" = let
          pageCacheKey = "wiki$uri$is_args$args";
          robotsTxt = pkgs.writeText "dfwk-robots.txt" ''
            User-agent: *
            Disallow: /index.php?
            Disallow: /api.php
            Disallow: /rest.php
            Disallow: /Special:
            Disallow: /Служебная:
            Disallow: /%D0%A1%D0%BB%D1%83%D0%B6%D0%B5%D0%B1%D0%BD%D0%B0%D1%8F:
            Disallow: /*?oldid=
            Disallow: /*?diff=
            Disallow: /*?action=history
          '';
        in {
          serverAliases = [ "www.dfwk.ru" ];
          enableACME = true;
          forceSSL = true;
          default = true; 

          extraConfig = ''
            add_header X-Cache $upstream_cache_status always;
          '';

          locations."= /robots.txt" = {
            alias = "${robotsTxt}";
            extraConfig = "default_type text/plain;";
          };

          locations."= /favicon.ico" = {
            root = "/sites/dfwk.ru/favicon/";
            tryFiles = "/favicon.ico =404";
            extraConfig = "expires 60d;";
          };

          # Umami lives under /statistics (BASE_PATH); proxy_pass keeps the prefix.
          locations."= /statistics" = { proxyPass = "http://127.0.0.1:3000"; };
          locations."^~ /statistics/" = { proxyPass = "http://127.0.0.1:3000"; };

          # NOTE: MediaWiki never purges /images or /skins|resources|extensions (their
          # URLs stay the same across re-uploads and across wiki updates). After a
          # MediaWiki update, and after re-uploading a file, empty the whole zone on
          # the host:  rm -rf /var/cache/nginx/pagecache/*
          locations."/images/" = {
            root = "/sites/dfwk.ru";
            extraConfig = ''
              expires 7d;
              try_files $uri @wiki;
            '';
          };

          locations."~ ^/images/(deleted|archive|tmp)/|\\.(ht|git|svn)" = {
            extraConfig = "return 403;";
          };
          locations."~ ^/(skins|resources|extensions)/" = {
            proxyPass = "http://192.168.250.2:80";
            extraConfig = pageCacheCommon pageCacheKey + ''
              proxy_cache_valid 200 30d;
              expires 30d;
            '';
          };
          locations."= /load.php" = {
            proxyPass = "http://192.168.250.2:80";
            extraConfig = pageCacheCommon pageCacheKey;
          };

          # articles (pretty URLs)
          locations."/" = {
            proxyPass = "http://192.168.250.2:80";
            extraConfig = pageCacheCommon pageCacheKey + ''
              proxy_cache_bypass $pagecache_skip;
              proxy_no_cache    $pagecache_skip;
              proxy_set_header Accept-Language $pagecache_accept_language;
            '';
          };

          locations."@wiki" = { proxyPass = "http://192.168.250.2:80"; };
        };

        "pagecache-purge" = {
          serverName = "_";
          listen = [ { addr = "192.168.250.1"; port = 1080; } ];
          extraConfig = ''
            allow 192.168.250.2;
            deny all;
          '';
          locations."/" = {
            extraConfig = ''
              if ($request_method != PURGE) { return 405; }
              cache_purge_response_type text;
              proxy_cache_purge pagecache "wiki$uri$is_args$args";
            '';
          };
        };

        "chuck.dfwk.w1l.ru" = {
          enableACME = true;
          forceSSL = true;

          locations."= /favicon.ico" = {
            root = "/sites/dfwk.ru/favicon/";
            tryFiles = "/favicon.ico =404";
            extraConfig = "expires 60d;";
          };
          locations."/" = {
            proxyPass = "http://192.168.250.3:80";
          };
          extraConfig = ''
            if ($http_content_type ~* "multipart") {
                return 403;
            }
          '';
        };

        "chuck.dfwk.ru" = {
          enableACME = true;
          forceSSL = true;

          locations = srirachaLocations;
        };

        "forum.dfwk.ru" = {
          enableACME = true;
          forceSSL = true;

          locations."= /favicon.ico" = {
            root = "/sites/dfwk.ru/favicon/";
            tryFiles = "/favicon.ico =404";
            extraConfig = "expires 60d;";
          };
          locations."/" = {
            proxyPass = "http://192.168.250.4:80";
          };
        };

        "dfst.w1l.ru" = {
          enableACME = true;
          forceSSL = true;

          locations."= /favicon.ico" = {
            root = "${pkgs.dfst}/public/images/";
            tryFiles = "/favicon.ico =404";
            extraConfig = "expires 60d;";
          };

          locations."/images/stories/" = {
            alias = "/sites/dfst/files/images/stories/";
          };

          locations."/" = {
            root = "${pkgs.dfst}/public";
            tryFiles = "$uri @puma";
          };

          locations."@puma" = {
            proxyPass = "http://192.168.250.5:3000";
          };
        };

        "dfst.ru" = {
          enableACME = false;
          forceSSL = false;

          locations."= /favicon.ico" = {
            root = "${pkgs.dfst}/public/images/";
            tryFiles = "/favicon.ico =404";
            extraConfig = "expires 60d;";
          };

          locations."/images/stories/" = {
            alias = "/sites/dfst/files/images/stories/";
          };

          locations."/" = {
            root = "${pkgs.dfst}/public";
            tryFiles = "$uri @puma";
          };

          locations."@puma" = {
            proxyPass = "http://192.168.250.5:3000";
          };
        };
      };
    };

    mysqlBackup = {
      enable = true;
      databases = [ "dfwk" "chuck" "forum" ];
      location = "/sites/mysql_backup";
    };

    postgresqlBackup = {
      enable = true;
      databases = [ "dfst" "umami" "schuck" ];
      location = "/sites/postgre_backup";
    };

    crowdsec = {
      enable = true;
      autoUpdateService = true;
      name = "dfwk.ru";
      extraGroups = [ "nginx" ];
      readOnlyPaths =[
        "/var/log/nginx/"
      ];

      settings = {
        acquisitions = [
          {
            source = "file";
            filenames = [
              "/var/log/nginx/*.log"
            ];
            labels = {  
              type = "nginx";
            };
          }
          {
            appsec_configs = [
              "crowdsecurity/appsec-default"
              "dfwk/sriracha-report-challenge"
              "dfwk/wiki-createaccount-challenge"
            ];
            labels = {
              type = "appsec";
            };
            listen_addr = "127.0.0.1:7422";
            source = "appsec";
          }
        ];

        appsecConfigs = [
          {
            name = "dfwk/sriracha-report-challenge";
            inband = {
              pre_eval = [
                {
                  filter = ''
                    req.Host startsWith "chuck.dfwk.ru" &&
                    req.URL.Path in ["/sriracha/", "/sriracha"] &&
                    req.URL.RawQuery contains "action=report"
                  '';
                  apply = [
                    ''SetRemediation("captcha")''
                    ''DropRequest("report requires captcha")''
                  ];
                }
              ];
            };
          }
          {
            name = "dfwk/wiki-createaccount-challenge";
            inband = {
              pre_eval = [
                {
                  filter = ''
                    lower(req.Host) in ["dfwk.ru", "www.dfwk.ru"] &&
                    (
                      any(ExtractQueryParam("/?" + req.URL.RawQuery, "title"), {
                        lower(ReplaceAll(#, " ", "_")) in [
                          "special:createaccount",
                          "служебная:создать_учётную_запись",
                          "служебная:создать_пользователя",
                          "служебная:зарегистрироваться",
                          "special:userlogin/signup",
                          "служебная:вход/signup",
                          "служебная:userlogin/signup"
                        ]
                      }) ||
                      any(ExtractQueryParam("/?" + req.URL.RawQuery, "type"), {
                        lower(#) == "signup"
                      }) ||
                      lower(ReplaceAll(req.URL.Path, " ", "_")) in [
                        "/special:createaccount",
                        "/служебная:создать_учётную_запись",
                        "/служебная:создать_пользователя",
                        "/служебная:зарегистрироваться",
                        "/special:userlogin/signup",
                        "/служебная:вход/signup",
                        "/служебная:userlogin/signup"
                      ]
                    )
                  '';
                  apply = [
                    ''SetRemediation("captcha")''
                    ''DropRequest("account creation requires captcha")''
                  ];
                }
              ];
            };
          }
        ];

        parsers = {
          s02Enrich = [
            {
              name = "chuck404BSWhitelist";
              description = "fix problem with false positives in chuck";
              whitelist = {
                reason = "ignore thumbnails";
                expression = [
                  "evt.Parsed.request contains '/df/thumb'"
                  "evt.Parsed.request contains '/hh/thumb'"
                  "evt.Parsed.request contains '/rl/thumb'"
                ];
              };
            }
          ];
        };

        profiles = [
          {
            name = "default_ip_remediation";
            filters = [
              "Alert.Remediation == true && Alert.GetScope() == 'Ip'"
            ];
            decisions = [
              {
                type = "captcha";
                duration = "2h";
              }
            ];
            on_success = "break";
          }
          {
            name = "default_range_remediation";
            filters = [
              "Alert.Remediation == true && Alert.GetScope() == 'Range'"
            ];
            decisions = [
              {
                type = "captcha";
                duration = "4h";
              }
            ];
            on_success = "break";
          }
        ];

        console.enrollKeyFile = "/sites/crowdsec_secret";
        config.api.server.online_client.credentials_path = "${config.services.crowdsec.settings.config.config_paths.data_dir}/online_api_credentials.yaml";
      };

      hub = {
        collections = [
          "crowdsecurity/linux"
          "crowdsecurity/nginx"
          "crowdsecurity/http-dos"
          "crowdsecurity/appsec-virtual-patching"
          "crowdsecurity/appsec-generic-rules"
        ];
        scenarios = [
          "crowdsecurity/http-crawl-non_statics"
          "crowdsecurity/ban-defcon-drop_range"
        ];
        appsec-configs = [
          "crowdsecurity/appsec-default"
          "crowdsecurity/appsec-bot-challenge-exclude-search-engines"
          "crowdsecurity/appsec-bot-challenge-exclude-crawler-files"
        ];
        appsec-rules = [
          "crowdsecurity/base-config"
        ];
      };
      
    };
  };

  containers = {
    wiki = {
      config = import ./containers/wiki.nix { inherit system lib pkgs config; };  # pkgs is overrided inside container function so php overlay arent passed to pkgs, so evalute module before passing in config
      autoStart = true;
      ephemeral = true;
      bindMounts = {
        "/images" = { hostPath = "/sites/dfwk.ru/images"; isReadOnly = false; };
        "/secrets" = { hostPath = "/sites/dfwk.ru/secrets"; };
      };


      privateNetwork = true;
      hostAddress = "192.168.250.1";
      localAddress = "192.168.250.2";
    };

    chuck = {
      config = import ./containers/chuck.nix { inherit system pkgs config; }; 
      autoStart = true;
      ephemeral = true;
      bindMounts = {
        "/site" = { hostPath = "/sites/chuck.dfwk.ru"; isReadOnly = false; };  # too many dynamic content inside site folder to keep site in store, engine no longer supported since 2013
      };

      privateNetwork = true;
      hostAddress = "192.168.250.1";
      localAddress = "192.168.250.3";
    };

    forum = {
      config = import ./containers/forum.nix { inherit system pkgs config; };
      autoStart = true;
      ephemeral = true;
      bindMounts = {
        "/site" = { hostPath = "/sites/forum.dfwk.ru"; isReadOnly = false; };  # failed to solve plugin installation process in reasanoble timeframe may be return to this later
      };

      privateNetwork = true;
      hostAddress = "192.168.250.1";
      localAddress = "192.168.250.4";
    };

    dfst = {
      config = import ./containers/dfst.nix { inherit system pkgs; };
      autoStart = true;
      ephemeral = true;
      bindMounts = {
        "/site"           = { hostPath = "/sites/dfst/files"; isReadOnly = false; };
        "/run/postgresql" = { hostPath = "/run/postgresql"; };
        "/secrets"        = { hostPath = "/sites/dfst/secrets"; };
      };

      privateNetwork = true;
      hostAddress  = "192.168.250.1";
      localAddress = "192.168.250.5";
    };

    schuck = {
      config = import ./containers/sriracha.nix { inherit system pkgs; };
      autoStart = true;
      ephemeral = true;
      bindMounts = {
        "/data"           = { hostPath = "/sites/schuck"; isReadOnly = false; };
        "/run/postgresql" = { hostPath = "/run/postgresql"; };
      };

      privateNetwork = true;
      hostAddress = "192.168.250.1";
      localAddress = "192.168.250.6";
    };

  };

  systemd.services."container@dfst" = {
    after = [ "postgresql.target" ];
    requires = [ "postgresql.target" ];
  };

  systemd.services."container@schuck" = {
    after = [ "postgresql.target" ];
    requires = [ "postgresql.target" ];
    partOf = [ "postgresql.service" ];
  };

  nix = {
    extraOptions = "experimental-features = nix-command flakes";
    gc.automatic = true;
    gc.options = "--delete-older-than 14d";
    settings = { 
      trusted-users = [
        "root"
        "deploy"
      ];
    };
  };

  environment.systemPackages = with pkgs; [ 
    vim
    tmux
    restic
  ];

   system.stateVersion = "26.11";
}