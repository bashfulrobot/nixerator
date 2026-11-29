{
  globals,
  pkgs,
  config,
  lib,
  ...
}:
let
  cfg = config.server.kvm;

in
{

  options = {
    server.kvm = {
      enable = lib.mkEnableOption "KVM and virt manager";

      trustedBridgePrefix = lib.mkOption {
        type = lib.types.str;
        default = "vbr-";
        example = "vbr-";
        description = ''
          Interface-name prefix for Terraform-created per-cluster libvirt NAT
          networks. Any bridge whose name starts with this prefix is trusted
          in the host firewall with a single wildcard rule
          (iifname "<prefix>*" accept), so new NAT-mode clusters need no
          change here as long as their network follows the convention. The
          terraform-talos module names its NAT network's bridge
          "vbr-<cluster_name>" (e.g. vbr-spitfire) via the libvirt_network
          resource's bridge.name — keep this equal to that prefix. Set to ""
          to disable the wildcard. Irrelevant for bridge-mode clusters (e.g.
          darkstar on srv), which attach to an existing host bridge (br0)
          instead of a libvirt-managed NAT network.
        '';
      };

      haltPollNs = lib.mkOption {
        type = lib.types.nullOr lib.types.ints.unsigned;
        default = null;
        example = 0;
        description = ''
          Override (nanoseconds) for the base `kvm` module's `halt_poll_ns`
          parameter. `null` (the default) emits nothing and leaves the kernel
          default in place, so enabling `server.kvm` on a new host changes no
          virtualisation tuning until that host explicitly opts in. Set a
          value to emit `options kvm halt_poll_ns=<n>` via
          `boot.extraModprobeConfig`.

          The upstream kernel default is 200000 (200us): an idle vCPU
          busy-polls for up to this long before scheduling out, trading host
          CPU (and heat) for lower guest wakeup latency. On an overcommitted
          hypervisor running latency-tolerant guests (e.g. srv's darkstar
          Talos VMs), several chatty guests keep those poll loops warm and
          burn host cycles the guests never account as work. 0 disables
          polling entirely (srv's choice, set in hosts/srv/modules.nix);
          50000 (50us) is a middle ground to fall back to if 0 regresses
          guest latency.

          `halt_poll_ns` belongs to the base `kvm` module, not `kvm-intel`,
          so the modprobe line targets `kvm`. Caveat: modprobe.d options only
          apply when the module loads, and `kvm` stays pinned in memory while
          any guest runs, so a `nixos-rebuild switch` does NOT retune a live
          hypervisor. The new value lands on the next reboot. For a no-reboot
          change, write /sys/module/kvm/parameters/halt_poll_ns directly (the
          live knob, also handy for an A/B test before committing a value).
        '';
      };

      vfioPciIds = lib.mkOption {
        type = lib.types.listOf (lib.types.strMatching "[0-9a-f]{4}:[0-9a-f]{4}");
        default = [ ];
        example = [ "8086:3ea0" ];
        description = ''
          PCI vendor:device IDs to hand to vfio-pci at boot, for passing whole
          devices through to a guest. Non-empty turns on the IOMMU
          (`intel_iommu=on iommu=pt`), loads vfio-pci in the initrd, claims
          the listed IDs there, and adds `softdep i915 pre: vfio-pci` so an
          Intel iGPU is bound to vfio-pci before i915 can grab it. The host
          loses that device (an iGPU means no host console output, which a
          headless hypervisor never uses). Needs a reboot; `switch` alone
          does not rebind a device already owned by i915.

          srv uses it for the UHD 620 (8086:3ea0) passed to darkstar-wk01 for
          Silo/Jellyfin Quick Sync transcoding. Its MX250 (10de:1d13) has no
          NVENC encoder, so it is not passed through.
        '';
      };

      routing = {
        enable = lib.mkEnableOption "KVM network routing and NAT configuration";

        externalInterface = lib.mkOption {
          type = lib.types.str;
          default = "eth0";
          description = "External network interface for NAT.";
        };

        internalInterfaces = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [
            "virbr1"
            "virbr2"
            "virbr3"
            "virbr4"
            "virbr5"
            "virbr6"
            "virbr7"
          ];
          description = "List of KVM bridge interfaces for internal networks.";
        };

        proxyArpInterfaces = lib.mkOption {
          type = lib.types.listOf lib.types.str;
          default = [ ];
          description = "List of interfaces to enable proxy ARP on.";
        };
      };
    };
  };

  config = lib.mkIf cfg.enable {

    # Install necessary packages
    environment.systemPackages = with pkgs; [

      # keep-sorted start case=no numeric=yes
      guestfs-tools # Extra tools for accessing and modifying virtual machine disk images
      spice
      spice-gtk
      spice-protocol
      virt-manager
      virt-viewer
      virtio-win
      win-spice
      # keep-sorted end
    ];

    # Add user to libvirtd group
    users.users."${globals.user.name}".extraGroups = [
      "libvirtd"
      "qemu"
      "kvm"
      "qemu-libvirtd"
      "lxd"
    ];

    virtualisation = {
      libvirtd = {
        enable = true;
        allowedBridges = [
          "virbr0"
          "br0"
          "virbr1"
          "virbr2"
          "virbr3"
          "virbr4"
          "virbr5"
          "virbr6"
          "virbr7"
        ];
        onBoot = "start";
        onShutdown = "suspend";
        # https://github.com/tompreston/qemu-ovmf-swtpm
        # qemu = {
        #   swtpm.enable = true;
        #   ovmf.enable = true;
        #   ovmf.packages = [ pkgs.OVMFFull.fd ];
        # };
      };

      spiceUSBRedirection.enable = true;

    };

    # Tune idle vCPU halt-polling only when a host opts in via
    # server.kvm.haltPollNs (null, the default, emits nothing and keeps the
    # kernel default). See that option for the full rationale and the
    # reboot caveat. extraModprobeConfig is types.lines, so this composes
    # with any other host's modprobe options.
    boot.extraModprobeConfig = lib.concatStringsSep "\n" (
      lib.optional (cfg.haltPollNs != null) "options kvm halt_poll_ns=${toString cfg.haltPollNs}"
      ++ lib.optionals (cfg.vfioPciIds != [ ]) [
        "options vfio-pci ids=${lib.concatStringsSep "," cfg.vfioPciIds}"
        "softdep i915 pre: vfio-pci"
      ]
    );

    # PCI passthrough (server.kvm.vfioPciIds): IOMMU on, vfio-pci claims the
    # devices from the initrd, before any host driver loads.
    boot.kernelParams = lib.mkIf (cfg.vfioPciIds != [ ]) [
      "intel_iommu=on"
      "iommu=pt"
      "vfio-pci.ids=${lib.concatStringsSep "," cfg.vfioPciIds}"
    ];
    boot.initrd.kernelModules = lib.mkIf (cfg.vfioPciIds != [ ]) [
      "vfio_pci"
      "vfio"
      "vfio_iommu_type1"
    ];

    # Optional routing configuration
    boot.kernel.sysctl = lib.mkIf cfg.routing.enable (
      {
        # Enable IP forwarding
        "net.ipv4.ip_forward" = 1;
        # controls whether packets traversing a Linux bridge will be passed through iptables' FORWARD chain. When set to 1 (enabled), it allows iptables rules to affect bridged (as opposed to just routed) traffic.
        "net.bridge.bridge-nf-call-iptables" = 1;
        "net.ipv4.conf.all.forwarding" = 1;
        "net.ipv6.conf.all.forwarding" = 1;
        "net.ipv4.conf.all.proxy_arp" = lib.mkIf (cfg.routing.proxyArpInterfaces != [ ]) 1;
      }
      // lib.listToAttrs (
        map (iface: {
          name = "net.ipv4.conf.${iface}.proxy_arp";
          value = 1;
        }) cfg.routing.proxyArpInterfaces
      )
    );

    # extraInputRules (used just below for trustedBridgePrefix, and by
    # server.postgres.allowedCIDRs) is only ever emitted into the ruleset by
    # the nftables firewall backend module; the iptables backend declares the
    # option but silently ignores it. Force nftables on here so this module's
    # firewall rules actually take effect. mkDefault lets a host that manages
    # nftables elsewhere win.
    networking.nftables.enable = lib.mkDefault true;

    networking = {
      nat = lib.mkIf cfg.routing.enable {
        enable = true;
        inherit (cfg.routing) externalInterface;
        # Note
        # - for every routed network created in Terraform, you need to add a new internal interface here
        # - and a static route needs to be added to the LAN router for the new network
        inherit (cfg.routing) internalInterfaces;
      };

      # mkMerge (not a plain assignment) because networking.firewall gets two
      # independent contributions here: the unconditional trustedBridgePrefix
      # wildcard rule below, and the routing.enable-gated block (allowPing,
      # allowedTCPPorts, extraCommands, etc.) further down. Writing both as
      # plain `firewall = { ... }` attrsets would be a duplicate-attribute
      # definition error.
      firewall = lib.mkMerge [
        # Trust every per-cluster libvirt NAT network sharing the naming
        # convention with one wildcard rule, so a new Terraform NAT-mode
        # cluster (e.g. vbr-blackhole) works without editing this module.
        # Same underlying reason the archived Incus module trusted its own
        # NAT bridge: nixos-fw's default-drop input policy silently eats
        # DHCP/DNS replies on the bridge unless the interface is explicitly
        # trusted.
        {
          extraInputRules = lib.optionalString (cfg.trustedBridgePrefix != "") ''
            iifname "${cfg.trustedBridgePrefix}*" accept comment "trust libvirt per-cluster NAT networks"
          '';
        }

        (lib.mkIf cfg.routing.enable {
          enable = true;
          allowPing = true;
          allowedTCPPorts = [ ]; # Empty since we're allowing all traffic
          allowedUDPPorts = [ ]; # Empty since we're allowing all traffic
          extraCommands = lib.mkBefore ''
            # Allow all incoming and outgoing traffic on all interfaces
            iptables -A INPUT -j ACCEPT
            iptables -A OUTPUT -j ACCEPT
            iptables -A FORWARD -j ACCEPT
          '';
        })
      ];
    };

  };
}
