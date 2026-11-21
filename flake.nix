{
  inputs.nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";

  outputs =
    { nixpkgs, ... }:
    let
      forAll = nixpkgs.lib.genAttrs [
        "x86_64-linux"
        "aarch64-linux"
      ];
    in
    {
      devShells = forAll (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
        in
        {
          default = pkgs.mkShell {
            packages = with pkgs; [
              opentofu
              openstackclient
              ssh-to-age
              sops
              jq # used by nixos-anywhere's terraform scripts
            ];
            # OS_CLOUD: export it yourself (PCP-XXXXXXX) for the openstack CLI
          };
        }
      );
    };
}
