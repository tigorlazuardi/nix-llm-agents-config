{
  fetchurl,
  buildNpmPackage,
  lib,
  nodejs,
}:
let
  lock = (import ./pi-plugin-lock.nix)."pi-permission-system";
in
buildNpmPackage {
  pname = "pi-permission-system";
  version = lock.version;

  src = fetchurl {
    url = lock.src;
    hash = lock.hash;
  };

  # Source-shipped extension (pi.extensions ./src/index.ts). Runtime deps (zod,
  # jsonc-parser, web-tree-sitter, tree-sitter-bash wasm) come from the adjacent
  # lock; peers are supplied by pi itself.
  postPatch = ''
    cp ${./pi-permission-system-package-lock.json} package-lock.json
    ${nodejs}/bin/node -e 'const fs = require("fs"); const p = require("./package.json"); delete p.devDependencies; delete p.peerDependencies; fs.writeFileSync("package.json", JSON.stringify(p, null, 2) + "\n")'
  '';

  npmDepsHash = lock.npmDepsHash;
  npmInstallFlags = [
    "--omit=dev"
    "--omit=peer"
  ];
  npmPackFlags = [ "--ignore-scripts" ];
  dontNpmBuild = true;
  dontNpmPrune = true;

  meta = {
    description = "Permission enforcement (path, external_directory, bash, tools) for Pi";
    homepage = "https://github.com/gotgenes/pi-packages/tree/main/packages/pi-permission-system";
    license = lib.licenses.mit;
  };
}
