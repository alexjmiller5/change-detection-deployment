{ config, pkgs, lib, ... }:

let
  secrets = if builtins.pathExists ./secrets.nix
            then import ./secrets.nix
            else { tailscaleAuthKey = null; };
in {
  # Networking
  networking.hostName = lib.mkForce "changedetection";
  networking.useDHCP = true;

  # Firewall — SSH + Tailscale only (Funnel traffic arrives via tailscale0)
  networking.firewall = {
    enable = true;
    allowedTCPPorts = [ 22 ];
    allowedUDPPorts = [ config.services.tailscale.port ];
    trustedInterfaces = [ "tailscale0" ];
    checkReversePath = "loose";
  };

  # Tailscale
  services.tailscale = {
    enable = true;
    useRoutingFeatures = "server";
    authKeyFile = lib.mkIf (secrets.tailscaleAuthKey != null) "/etc/tailscale/authkey";
  };

  environment.etc."tailscale/authkey" = lib.mkIf (secrets.tailscaleAuthKey != null) {
    text = secrets.tailscaleAuthKey;
    mode = "0400";
  };

  # Tailscale Funnel — expose changedetection.io publicly via HTTPS
  systemd.services.tailscale-funnel = {
    description = "Tailscale Funnel for changedetection.io";
    after = [ "tailscaled.service" ];
    wants = [ "tailscaled.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.tailscale ];
    script = ''
      # Wait for tailscale to be connected
      while ! tailscale status --json 2>/dev/null | ${pkgs.jq}/bin/jq -e '.Self.Online' > /dev/null 2>&1; do
        sleep 5
      done
      tailscale funnel --bg 5000
    '';
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
  };

  # Podman for declarative containers (no Docker daemon needed)
  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
    defaultNetwork.settings.dns_enabled = true;
  };

  virtualisation.oci-containers.backend = "podman";

  # Create shared container network
  systemd.services.podman-network-changedetection = {
    description = "Create podman network for changedetection";
    after = [ "podman.service" ];
    wantedBy = [ "multi-user.target" ];
    path = [ pkgs.podman ];
    script = ''
      podman network exists changedetection-net || podman network create changedetection-net
    '';
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
  };

  # changedetection.io container
  virtualisation.oci-containers.containers.changedetection = {
    image = "ghcr.io/dgtlmoon/changedetection.io:latest";
    ports = [ "127.0.0.1:5000:5000" ];
    volumes = [ "changedetection-data:/datastore" ];
    environment = {
      PLAYWRIGHT_DRIVER_URL = "ws://browser-chrome:3000";
      TZ = "America/New_York";
      FETCH_WORKERS = "5";
      BASE_URL = "https://changedetection.tailee59b5.ts.net";
      USE_X_SETTINGS = "1";
    };
    dependsOn = [ "browser-chrome" ];
    extraOptions = [ "--network=changedetection-net" ];
  };

  # Headless Chrome browser for JavaScript-heavy pages (career sites)
  virtualisation.oci-containers.containers.browser-chrome = {
    image = "dgtlmoon/sockpuppetbrowser:latest";
    environment = {
      SCREEN_WIDTH = "1920";
      SCREEN_HEIGHT = "1024";
      SCREEN_DEPTH = "16";
      MAX_CONCURRENT_CHROME_PROCESSES = "5";
    };
    extraOptions = [ "--network=changedetection-net" ];
  };

  # Ensure containers start after the network is created
  systemd.services.podman-changedetection.after = [ "podman-network-changedetection.service" ];
  systemd.services.podman-changedetection.requires = [ "podman-network-changedetection.service" ];
  systemd.services.podman-browser-chrome.after = [ "podman-network-changedetection.service" ];
  systemd.services.podman-browser-chrome.requires = [ "podman-network-changedetection.service" ];

  # SSH
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = "prohibit-password";
      PasswordAuthentication = false;
    };
  };

  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIO7ZCS39YKZ+E/U0aFXe6qfBTfPOgT6NWN7LoOddv7/0"
  ];

  # Packages
  environment.systemPackages = with pkgs; [
    vim
    wget
    curl
    htop
    jq
  ];

  time.timeZone = "America/New_York";

  system.autoUpgrade = {
    enable = true;
    allowReboot = false;
  };

  system.stateVersion = lib.mkForce "25.11";
}
