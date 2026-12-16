{
  inputs = {
    nixpkgs.url = "nixpkgs/nixos-26.11";
    deploy-rs.url = "github:serokell/deploy-rs";
    legacy-php.url = "github:fossar/nix-phps";

    dfst = { # currently not public
      url = "git+ssh://gitea@h.w1l.ru/MEXAHOTABOP/dfst.git?ref=master";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  outputs = { self, nixpkgs, legacy-php, deploy-rs, dfst }:
  let
    system = "x86_64-linux";
    dfstPkg = dfst.packages.${system}.dfst;
    pkgs = import nixpkgs {
      inherit system;
      overlays = [ 
        legacy-php.overlays.default
        (final: prev:{
          cs-openresty-bouncer = prev.callPackage ./pkgs/cs-openresty-bouncer { };
          sriracha = prev.callPackage ./pkgs/sriracha { };
          dfst = dfstPkg;
          # is-localhost-ip bind()s to the client IP; net.ipv4.ip_nonlocal_bind
          # makes every IPv4 "local", so Umami would store no country.
          umami = prev.umami.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              substituteInPlace src/lib/detect.ts \
                --replace-fail 'return await isLocalhost(ip);' 'return ipaddr.parse(ip).range() !== "unicast";' \
                --replace-fail 'const ip = payload?.ip || getIpAddress(request.headers);' 'const ip = getIpAddress(request.headers) ?? "";'
            '';
          });
          openresty = (prev.openresty.override {
            modules = [ nixpkgs.legacyPackages.${system}.nginxModules.cache-purge ];
          }).overrideAttrs (finalAttrs: previousAttrs: {
            # OpenResty uses LuaJIT; luaPackages default to Lua 5.5 in 26.11.
            postInstall = previousAttrs.postInstall + ''
              cp -r ${final.luajit_openresty.pkgs.lua-resty-http}/share/lua/5.1/* $out/lualib/
              cp -r ${final.luajit_openresty.pkgs.lua-resty-openssl}/share/lua/5.1/* $out/lualib/
              cp -r ${final.cs-openresty-bouncer}/lua/lib/* $out/lualib/
            '';
          });
        })
      ];
    };

    updateWikiScript = pkgs.writeShellScript "update-wiki" ''
      export PATH="${pkgs.lib.makeBinPath [ pkgs.nix pkgs.nix-prefetch-scripts pkgs.git ]}:$PATH"
      cd "$(git rev-parse --show-toplevel 2>/dev/null || pwd)"
      exec ${pkgs.python3.withPackages (ps: with ps; [ requests packaging ])}/bin/python3 ${./pkgs/mediawiki/update-wiki.py} "$@"
    '';
  in {
    dfwkSystem = nixpkgs.lib.nixosSystem {
      inherit system;
      inherit pkgs;
      modules = [ 
        ./configuration.nix
      ];
    };

    devShells.${system}.default = with nixpkgs.legacyPackages.${system}; mkShell {
          buildInputs = [
            deploy-rs.outputs.packages.${system}.deploy-rs
          ];
    };

    # Bump MediaWiki core + extension pins (see pkgs/mediawiki/update-wiki.py).
    apps.${system}.update-wiki = {
      type = "app";
      program = "${updateWikiScript}";
    };

    deploy.nodes.dfwk = {
      hostname = "dfwk.w1l.ru";
      profiles.system = {
        sshUser = "deploy";
        user = "root";
        path = deploy-rs.lib.x86_64-linux.activate.nixos self.dfwkSystem;
      };
    };

    checks = builtins.mapAttrs (system: deployLib: deployLib.deployChecks self.deploy) deploy-rs.lib;
  };
}

