{ lib
, buildGoModule
, fetchFromGitea
, nix-update-script
}:

buildGoModule rec {
  pname = "sriracha";
  version = "2.2.6";

  src = fetchFromGitea {
    domain = "codeberg.org";
    owner = "tslocum";
    repo = "sriracha";
    rev = "v${version}";
    hash = "sha256-IRw/2onCPxESHJgzs0tUnyujgMwlJds+iMVtrqlfx8c=";
  };

  subPackages = [ "cmd/sriracha" ];

  vendorHash = "sha256-Sx8XILDjLoxHkFsY+O/4rDRihDKLB4bVG0tbyt0fVqU=";

  env.CGO_ENABLED = 0;

  ldflags = [
    "-s"
    "-w"
    "-X codeberg.org/tslocum/sriracha/internal/server.SrirachaVersion=${version}"
  ];

  # The server refuses to start unless ./static exists in its working directory.
  postInstall = ''
    mkdir -p $out/share/sriracha
    cp -r static $out/share/sriracha/static
  '';

  passthru.updateScript = nix-update-script { };

  meta = {
    description = "Imageboard and forum server";
    homepage = "https://codeberg.org/tslocum/sriracha";
    license = lib.licenses.lgpl3Only;
    mainProgram = "sriracha";
    platforms = lib.platforms.unix;
  };
}
