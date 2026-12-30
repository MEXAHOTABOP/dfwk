{ system, lib, pkgs, ... }:
let
  wiki-php = pkgs.php85; # https://www.mediawiki.org/wiki/Compatibility
in {
  imports = [ ../modules/services/web-apps/dfwk-mediawiki.nix ];
  networking.firewall.allowedTCPPorts = [ 80 ];
  services = {
    dfwk-mediawiki = {
      enable = true;
      package = pkgs.callPackage ../pkgs/mediawiki { };
      php = wiki-php;

      wgServer = "https://dfwk.ru";
      wgMainCacheType = "CACHE_ACCEL";
      wgSessionCacheType = "CACHE_DB";
      wgPasswordSender = "noreply@dfwk.ru";
      uploadsDir = "/images";
      smtp = {
        enable = true;
        host = "192.168.250.1";
        port = 25;
        idHost = "dfwk.ru";
        auth = false;
      };
      extensions = {
        ParserFunctions = null;
        Nuke = null;
        Cite = null;
        ConfirmEdit = null;
        WikiEditor = null;
        CodeEditor = null;
        CodeMirror = null;
        CheckUser = null;
        MultimediaViewer = null;
        SyntaxHighlight_GeSHi = null;
        ReplaceText = null;
        Scribunto = null; 
        Linter = null;
        #HTMLets = null; # deprecated
        #FancyBoxThumbs = null; # deprecated replaced with MultimediaViewer

        # WMF extensions are fetchgit-pinned to Gerrit REL1_47 heads: extdist
        CharInsert = pkgs.fetchgit { # https://www.mediawiki.org/wiki/Extension:CharInsert
          url = "https://gerrit.wikimedia.org/r/mediawiki/extensions/CharInsert.git";
          rev = "d37eb2aa7b55d2844cf891a25eef9592099e56e1";
          sha256 = "sha256-gwpw+061FnYLKFsCxU2KAdj2krxROarpHop4clCpTLM=";
        };
        RegexFunctions = pkgs.fetchgit { # https://www.mediawiki.org/wiki/Extension:RegexFunctions
          url = "https://gerrit.wikimedia.org/r/mediawiki/extensions/RegexFunctions.git";
          rev = "e55aa112493d46ba54a33c1f95c510cfc7201cc9";
          sha256 = "sha256-r+fw2GUF56o+6Jjti0TomOJEamPdWP0obIsd5S7xTas=";
        };
        Variables = pkgs.fetchgit { # https://www.mediawiki.org/wiki/Extension:Variables
          url = "https://gerrit.wikimedia.org/r/mediawiki/extensions/Variables.git";
          rev = "5af47b48793ddeb21af116c71edc3dd41b9d0584";
          sha256 = "sha256-f4mqhDLyRaR21WXiXXb9Y6dPAvw0lYGJTENDqb/BCdM=";
        };
        SimpleBatchUpload = pkgs.fetchgit { # https://www.mediawiki.org/wiki/Extension:SimpleBatchUpload update: release
          url = "https://github.com/ProfessionalWiki/SimpleBatchUpload.git";
          rev = "a4d7e419a08688fa27922144903505d3598988af";
          sha256 = "sha256-ktU2zj34fMicVDJPORtOb0632s708BBAJdMxed6NjZE=";
        };
        DFRawFunctions = pkgs.fetchgit { # fetchFromGitHub give unexpected results that cause using of cached revision regardless sha256 and rev, im waste a lot of time to debug it
          url = "https://github.com/MEXAHOTABOP/DFRawFunctions.git";
          rev = "0d92ea87750e0ee939d94e86b919d70fa212e129";
          sha256 = "sha256-ETA1MjsyuQGdFjD/QlVudi9VdQaeQIoHvOo2V7Hjo3A=";
        };
        DFDiagram = pkgs.fetchgit {
          url = "https://github.com/MEXAHOTABOP/DFDiagram.git";
          rev = "d3de1a7af4c69d71570327259d622a3e298fa4e4";
          sha256 = "sha256-Hr83mCJjeFG5Wu47V1b2utip0Yh9Ck+HERQ11TqQNwg=";
          fetchSubmodules = true;
        };
        CrawlerProtection = pkgs.fetchgit { # https://www.mediawiki.org/wiki/Extension:CrawlerProtection
          url = "https://github.com/mywikis/CrawlerProtection.git";
          rev = "973b976bf8b3695fac9c1eb1d6017e2c706bba62";
          sha256 = "sha256-86rZOFVVEXkKhogig9B+9Oqaz7I79M4VpeCK1D0LCOQ=";
        };
        UmamiAnalytics = pkgs.fetchgit { # https://www.mediawiki.org/wiki/Extension:UmamiAnalytics
          url = "https://gerrit.wikimedia.org/r/mediawiki/extensions/UmamiAnalytics.git";
          rev = "4bfdaae8889bf41101a7dbdf37147f7138d8d25f";
          sha256 = "sha256-yQ9h4mNrduh+wsfU8LwGQZC8KsCJZ4Oiq6MqYDfrVvE=";
        };
      };

      database = {
        host = "192.168.250.1";
        name = "dfwk";
        user = "dfwk";
        passwordFile = "/secrets/MysqlPass";
      };

      virtualHost = {
        hostName = "dfwk.ru";
        adminAddr = "igoreklim@gmail.com";
      };


      extraConfig = (builtins.readFile ../extra/dfwk/extra_config);

    };
    phpfpm = {
      phpPackage = wiki-php.withExtensions ({ enabled, all }: enabled ++ [ all.apcu all.luasandbox ]);
      phpOptions = { "session.upload_progress.enabled" = "Off"; };
    };
  };

  # Host nginx reads /sites/dfwk.ru/images directly; keep uploads readable.
  systemd.services."phpfpm-dfwk-mediawiki".serviceConfig.UMask = lib.mkForce "0022";

  environment.systemPackages = with pkgs; [ 
    python3 # needed for SyntaxHighlight_GeSHi
  ];


  system.stateVersion = "26.11";
}