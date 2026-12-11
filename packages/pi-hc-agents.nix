{
  fetchurl,
  buildNpmPackage,
  lib,
  nodejs,
}:
let
  lock = (import ./pi-plugin-lock.nix)."pi-hc-agents";
in
buildNpmPackage {
  pname = "pi-hc-agents";
  version = lock.version;

  src = fetchurl {
    url = lock.src;
    hash = lock.hash;
  };

  # Source-shipped extension (./extensions/index.ts). Only
  # @johnnywu/pi-agent-profiles is a runtime dependency; pi supplies the peers.
  postPatch = ''
    cp ${./pi-hc-agents-package-lock.json} package-lock.json
    ${nodejs}/bin/node -e 'const fs = require("fs"); const p = require("./package.json"); delete p.devDependencies; delete p.peerDependencies; delete p.peerDependenciesMeta; fs.writeFileSync("package.json", JSON.stringify(p, null, 2) + "\n")'
  '';

  npmDepsHash = lock.npmDepsHash;
  # pi-agent-profiles peers on pi-coding-agent, which pi itself provides; the
  # lockfile is generated with --legacy-peer-deps, so the build must match.
  npmFlags = [ "--legacy-peer-deps" ];
  npmInstallFlags = [
    "--omit=dev"
    "--omit=peer"
  ];
  npmPackFlags = [ "--ignore-scripts" ];
  dontNpmBuild = true;
  dontNpmPrune = true;

  meta = {
    description = "Interactive Pi subagents in Herdr Core (hc), alongside the legacy Herdr plugins";
    homepage = "https://github.com/jwu/pi-herdr-agents";
    license = lib.licenses.mit;
  };
}
