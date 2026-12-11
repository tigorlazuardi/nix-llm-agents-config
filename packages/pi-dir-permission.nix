{
  fetchurl,
  lib,
  runCommand,
}:
let
  lock = (import ./pi-plugin-lock.nix)."pi-dir-permission";
  src = fetchurl {
    url = lock.src;
    hash = lock.hash;
  };
in
runCommand "pi-dir-permission-${lock.version}"
  {
    meta = {
      description = "Workspace directory boundary for Pi file tools";
      homepage = "https://github.com/derangga/pi-extensions";
      license = lib.licenses.mit;
    };
  }
  ''
    package="$out/lib/node_modules/pi-dir-permission"
    mkdir -p "$package"
    tar -xzf ${src} --strip-components=1 -C "$package"

    # ponytail: fixed to ~/.local/state/herdr-core/*/files/**; make configurable
    # when a second always-allowed pattern exists. Upstream has no allowlist.
    substituteInPlace "$package/src/gate.ts" --replace-fail \
      '  if (isAllowed(allowedRoots, target)) {' \
      '  const herdrBase = `''${home}/.local/state/herdr-core/`;
      const herdrParts = target.startsWith(herdrBase) ? target.slice(herdrBase.length).split("/") : [];
      if (herdrParts.length >= 2 && herdrParts[1] === "files") {
        return undefined;
      }
      if (isAllowed(allowedRoots, target)) {'
  ''
