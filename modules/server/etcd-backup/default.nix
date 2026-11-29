{
  lib,
  pkgs,
  config,
  ...
}:
# etcd-backup -- nightly etcd snapshot of a Talos cluster, taken from the KVM
# host that runs it.
#
# Why here: darkstar has a single control-plane node, so losing etcd loses the
# cluster. The homelab repo only had a manual `just backup::etcd-backup` that
# wrote to a workstation; the newest snapshot was four months old when this was
# added (2026-11-28). srv already backs up /srv/nfs to B2 with restic at 03:00,
# so writing the snapshot under /srv/nfs before that run puts it off-site with no
# new credential or repo.
#
# Credential: a least-privilege talosconfig with only the os:etcd:backup role,
# generated once from an admin talosconfig and placed by hand:
#   talosctl config new --roles os:etcd:backup <file>
#   install -m 0600 -o root -g root <file> <talosconfigPath>
# It can take snapshots and nothing else (no reboot, no config read). The unit
# skips cleanly if the file is missing, so a fresh host does not fail its
# activation. Snapshots contain the cluster PKI; the directory is root-only and
# restic encrypts the off-site copy.
#
# Monitoring: each success writes homelab_backup_last_success_timestamp_seconds
# to node-exporter's textfile directory, which darkstar's Alloy scrape of srv
# forwards to Grafana Cloud. The homelab repo alerts when it goes stale.
let
  cfg = config.server.etcdBackup;
  textfileDir = "/var/lib/prometheus-node-exporter-text";

  script = pkgs.writeShellApplication {
    name = "etcd-backup";
    runtimeInputs = [
      pkgs.talosctl
      pkgs.coreutils
      pkgs.findutils
    ];
    text = ''
      if [ ! -s ${cfg.talosconfigPath} ]; then
        echo "etcd-backup: ${cfg.talosconfigPath} missing, skipping" >&2
        exit 0
      fi
      install -d -m 0700 ${cfg.outputDir}
      ts="$(date -u +%Y%m%dT%H%M%SZ)"
      out="${cfg.outputDir}/${cfg.clusterName}-etcd-$ts.snapshot"
      talosctl --talosconfig ${cfg.talosconfigPath} \
        -e ${cfg.endpoint} -n ${cfg.endpoint} etcd snapshot "$out.partial"
      mv "$out.partial" "$out"
      chmod 0600 "$out"
      # Keep the newest keepCount snapshots; restic holds the history.
      find ${cfg.outputDir} -maxdepth 1 -name '${cfg.clusterName}-etcd-*.snapshot' -printf '%T@ %p\n' \
        | sort -rn | tail -n +$(( ${toString cfg.keepCount} + 1 )) | cut -d' ' -f2- \
        | xargs -r rm -f --
      find ${cfg.outputDir} -maxdepth 1 -name '*.partial' -mmin +60 -delete
      install -d -m 0755 ${textfileDir}
      tmp="$(mktemp ${textfileDir}/.etcd_backup.XXXXXX)"
      printf '# HELP homelab_backup_last_success_timestamp_seconds Unix time of the last successful backup.\n# TYPE homelab_backup_last_success_timestamp_seconds gauge\nhomelab_backup_last_success_timestamp_seconds{backup="etcd",cluster="${cfg.clusterName}"} %s\n' "$(date +%s)" > "$tmp"
      chmod 0644 "$tmp"
      mv "$tmp" ${textfileDir}/etcd_backup_${cfg.clusterName}.prom
      echo "etcd-backup: wrote $out"
    '';
  };
in
{
  options.server.etcdBackup = {
    enable = lib.mkEnableOption "nightly Talos etcd snapshots into the restic-backed path";

    clusterName = lib.mkOption {
      type = lib.types.str;
      default = "darkstar";
      description = "Cluster name, used in snapshot file names and the metric label.";
    };

    endpoint = lib.mkOption {
      type = lib.types.str;
      example = "192.168.168.10";
      description = "Talos API address of a control-plane node (used as both endpoint and node).";
    };

    talosconfigPath = lib.mkOption {
      type = lib.types.path;
      default = "/var/lib/etcd-backup/talosconfig";
      description = "Root-only talosconfig carrying only the os:etcd:backup role. Placed by hand; see the module header.";
    };

    outputDir = lib.mkOption {
      type = lib.types.str;
      default = "/srv/nfs/etcd-backups";
      description = "Where snapshots land. Must be under a path the host's restic backup covers.";
    };

    keepCount = lib.mkOption {
      type = lib.types.ints.positive;
      default = 14;
      description = "Local snapshots to keep; older ones live on in restic.";
    };

    schedule = lib.mkOption {
      type = lib.types.str;
      default = "*-*-* 02:30:00";
      description = "OnCalendar for the snapshot. Keep it ahead of the 03:00 restic run.";
    };
  };

  config = lib.mkIf cfg.enable {
    systemd.tmpfiles.rules = [
      "d /var/lib/etcd-backup 0700 root root -"
      "d ${cfg.outputDir} 0700 root root -"
      "d ${textfileDir} 0755 root root -"
    ];

    systemd.services.etcd-backup = {
      description = "Talos etcd snapshot for ${cfg.clusterName}";
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = lib.getExe script;
        TimeoutStartSec = "10min";
        UMask = "0077";
      };
    };

    systemd.timers.etcd-backup = {
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.schedule;
        Persistent = true;
        RandomizedDelaySec = "5min";
      };
    };

    # Expose the success timestamp through node-exporter's textfile collector.
    services.prometheus.exporters.node.extraFlags =
      lib.mkIf config.services.prometheus.exporters.node.enable
        [
          "--collector.textfile.directory=${textfileDir}"
        ];
  };
}
