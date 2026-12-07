{ system, lib, pkgs, ... }:
let
  wiki-php = pkgs.php83; # https://www.mediawiki.org/wiki/Compatibility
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
        Interwiki = null;
        Cite = null;
        ConfirmEdit = null;
        WikiEditor = null;
        CodeEditor = null;
        MultimediaViewer = null;
        SyntaxHighlight_GeSHi = null;
        ReplaceText = null;
        #HTMLets = null; # deprecated
        #FancyBoxThumbs = null; # deprecated replaced with MultimediaViewer

        # WMF extensions are fetchgit-pinned to Gerrit REL1_43 heads: extdist
        CharInsert = pkgs.fetchgit { # https://www.mediawiki.org/wiki/Extension:CharInsert
          url = "https://gerrit.wikimedia.org/r/mediawiki/extensions/CharInsert.git";
          rev = "faf520b1e394c319c776450aad2bc859e3de3d5a";
          sha256 = "sha256-+7TM1nHSxyRUQZkyl1JwnKREvMoH2SmYXeYzsbukvKY=";
        };
        RegexFunctions = pkgs.fetchgit { # https://www.mediawiki.org/wiki/Extension:RegexFunctions
          url = "https://gerrit.wikimedia.org/r/mediawiki/extensions/RegexFunctions.git";
          rev = "b924a8c297bc01ca941d6a6a29e3a7d6ce29f714";
          sha256 = "sha256-gN0HLWc80eBAfuJGZi27hmsXKVVQJv0p0bnHPV2FHrE=";
        };
        Variables = pkgs.fetchgit { # https://www.mediawiki.org/wiki/Extension:Variables
          url = "https://gerrit.wikimedia.org/r/mediawiki/extensions/Variables.git";
          rev = "77ecc7e0c0c50fa639d3d1ab9bf1c5d147b882b0";
          sha256 = "sha256-EDgN0R01plQTW3oI5B617eUJjOF1u4A5LFAv+uHsPnY=";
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
        Nuke = pkgs.fetchgit { # https://www.mediawiki.org/wiki/Extension:Nuke
          url = "https://gerrit.wikimedia.org/r/mediawiki/extensions/Nuke.git";
          rev = "1250e9e72e3168175ec810f5e7e33f54652e9353";
          sha256 = "sha256-jVkMTXsepl5q6EgDKlE5hqJBE1d4o6F357DLXxn4Ywo=";
        };
        CodeMirror = pkgs.fetchgit { # https://www.mediawiki.org/wiki/Extension:CodeMirror
          url = "https://gerrit.wikimedia.org/r/mediawiki/extensions/CodeMirror.git";
          rev = "e72eb51834ddda37b82847479eff9a2aa4386b4d";
          sha256 = "sha256-HBxK44si6WLPaFnU6Xx1YqsVL/T0ZY53EOUQostXYJQ=";
        };
        CrawlerProtection = pkgs.fetchgit { # https://www.mediawiki.org/wiki/Extension:CrawlerProtection
          url = "https://github.com/mywikis/CrawlerProtection.git";
          rev = "973b976bf8b3695fac9c1eb1d6017e2c706bba62";
          sha256 = "sha256-86rZOFVVEXkKhogig9B+9Oqaz7I79M4VpeCK1D0LCOQ=";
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
      phpPackage = wiki-php.withExtensions ({ enabled, all }: enabled ++ [ all.apcu ]);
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