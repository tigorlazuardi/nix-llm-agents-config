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
  ''
