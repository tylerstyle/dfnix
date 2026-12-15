{ config, lib, pkgs, ... }:

with lib;

let
  # acquire and dissect-target don't support nixpkgs' default Python (3.14) yet
  acquire = pkgs.python313Packages.toPythonApplication (
    pkgs.python313Packages.acquire.overridePythonAttrs (old: {
      propagatedBuildInputs = (old.propagatedBuildInputs or [ ]) ++ [
        pkgs.python313Packages.pycryptodome
      ];
    })
  );

  # dissect's command-line tools (target-query, target-shell, target-fs, rdump,
  # vma-extract, ...) with every dissect module, so they read VMFS, VMDK, VHDX
  # and the other formats. The environment's interpreter stays off the PATH.
  dissectEnv = pkgs.python313.withPackages (
    ps: [ ps.dissect ps.maxminddb ] ++ ps.dissect-target.optional-dependencies.full
  );
  dissect = pkgs.runCommand "dissect-tools-${pkgs.python313Packages.dissect.version}" { } ''
    mkdir -p $out/bin
    for tool in ${dissectEnv}/bin/*; do
      case "''${tool##*/}" in
        python* | idle* | pydoc* | ipython* | pygmentize | cffi-gen-src | cstruct-stubgen) ;;
        *) ln -s "$tool" $out/bin/ ;;
      esac
    done
  '';

  # Volatility 3 command-line aliases: upstream only installs `vol` and `volshell`,
  # but documentation and tutorials expect `volatility3` and `vol.py`.
  volatility3-aliases = pkgs.runCommand "volatility3-aliases" { } ''
    mkdir -p $out/bin
    ln -s ${pkgs.volatility3}/bin/vol $out/bin/volatility3
    ln -s ${pkgs.volatility3}/bin/vol $out/bin/vol.py
  '';

  # guymager reads the disks, so it runs as root. It's a Qt program: on the niri
  # session it reaches the display through xwayland-satellite, where niri's
  # startup grants root access (xhost +si:localuser:root).
  guymager-root = pkgs.writeShellApplication {
    name = "guymager-root";
    runtimeInputs = [ pkgs.guymager ];
    text = ''
      if [[ "''${1:-}" == "-h" || "''${1:-}" == "--help" ]]; then
        echo "usage: guymager-root [guymager options]"
        echo "Starts guymager as root on the current display (it reads the disks)."
        exit 0
      fi
      if [[ $EUID -eq 0 ]]; then
        exec guymager "$@"
      fi
      exec sudo DISPLAY="''${DISPLAY:-:0}" QT_QPA_PLATFORM=xcb ${pkgs.guymager}/bin/guymager "$@"
    '';
  };

  # gparted changes partition tables, so it runs as root, like guymager. Write
  # blocking stays as it is: gparted can only change a drive that was unblocked
  # as a target.
  gparted-root = pkgs.writeShellApplication {
    name = "gparted-root";
    runtimeInputs = [ pkgs.gparted ];
    text = ''
      if [[ "''${1:-}" == "-h" || "''${1:-}" == "--help" ]]; then
        echo "usage: gparted-root [device ...]"
        echo "Starts GParted as root on the current display."
        exit 0
      fi
      if [[ $EUID -eq 0 ]]; then
        exec gparted "$@"
      fi
      exec sudo DISPLAY="''${DISPLAY:-:0}" GDK_BACKEND=x11 ${pkgs.gparted}/bin/gparted "$@"
    '';
  };
in
{
  options.dfnix.forensics = {
    enable = mkOption {
      type = types.bool;
      default = true;
      description = "Install the complete digital forensics and incident response (DFIR) toolkit.";
    };
  };

  config = mkIf config.dfnix.forensics.enable {
    # Procedures the tools point to (e.g. dfmount for RAID, LVM and ZFS members)
    environment.etc."dfnix/playbooks".source = ../../docs/playbooks;

    # The field-kit stick image and its manifest: `dfkit write` and `dfkit verify`
    # take it from here (pkgs/fieldkit, docs/playbooks/live-*.md)
    environment.etc."dfnix/fieldkit".source = pkgs.fieldkit;

    # Supported filesystems for forensic mounting
    boot.supportedFilesystems = [
      "btrfs"
      "ext4"
      "f2fs"
      "ntfs"
      "vfat"
      "xfs"
      # Read-only pool import only; the lockdown is in modules/hardware/write-blocking.nix
      "zfs"
    ];

    # Core system packages
    environment.systemPackages = with pkgs; [
      # ------------------------------------------------------------------------
      # Primary Forensic Imaging & Mounting Tools
      # ------------------------------------------------------------------------
      dfdisk                  # Examiner's high-speed TUI forensic imager
      dfmount                 # Forensic write-blocked mounter & target unblocker suite
      libewf                  # Expert Witness Compression Format tools (ewfacquire, ewfexport)
      dcfldd                  # Forensically enhanced dd with live hashing
      dc3dd                   # DC3's dd: hashing, logging, verification
      guymager                # Graphical forensic imager (E01, AFF, raw; `guymager-root`)
      guymager-root           # Starts guymager as root on the session's display
      (makeDesktopItem {
        name = "guymager";
        desktopName = "Guymager Forensic Imager";
        genericName = "Graphical Forensic Imager";
        comment = "Acquire E01, AFF or raw images with hash verification (runs as root)";
        exec = "guymager-root";
        icon = "drive-harddisk";
        categories = [ "System" "Utility" ];
        keywords = [ "forensics" "imaging" "e01" "acquisition" "guymager" ];
      })
      ddrescue                # GNU data recovery for damaged and failing media
      ddrescueview            # Graphical viewer for ddrescue mapfiles
      afflib                  # Advanced Forensics Format utilities
      qemu-utils              # qemu-nbd for mounting virtual disk images (.vmdk, .qcow2, .vhd)
      partclone               # Images of used blocks only, per file system
      multipath-tools         # kpartx (partition maps incl. Apple, from images) and multipath
      bchunk                  # CD images: .bin/.cue to .iso
      ccd2iso                 # CloneCD images to .iso
      nrg2iso                 # Nero images to .iso
      mdf2iso                 # Alcohol 120% images to .iso

      # ------------------------------------------------------------------------
      # Hashing & Integrity
      # ------------------------------------------------------------------------
      hashdeep                # Recursive hash sets and audit mode (hashdeep, md5deep, sha256deep)
      rhash                   # Many hash algorithms in one pass (SHA-2/3, BLAKE2, ...)

      # ------------------------------------------------------------------------
      # File System Analysis, TSK & Carving
      # ------------------------------------------------------------------------
      sleuthkit               # The Sleuth Kit (fls, icat, mmls, fsstat, blkls)
      testdisk                # Partition recovery
      testdisk-qt             # Graphical Qt header-based file carver (qphotorec)
      foremost                # File carving tool
      scalpel                 # Multi-threaded file carving
      bulk_extractor          # Stream-based feature extraction (emails, URLs, credit cards)
      ext4magic               # Ext3/4 journal carving
      extundelete             # Ext3/4 undelete tool

      # ------------------------------------------------------------------------
      # Volume Decryption & Specialized Filesystem Drivers
      # ------------------------------------------------------------------------
      cryptsetup              # LUKS volume management
      dislocker               # BitLocker decryption
      libbde                  # BitLocker drive encryption library
      veracrypt               # TrueCrypt / VeraCrypt volume mounter
      apfs-fuse               # Apple APFS read-only FUSE driver
      apfsprogs               # APFS filesystem utilities
      libfsapfs               # APFS incl. encrypted volumes, read-only (fsapfsinfo, fsapfsmount)
      libfvde                 # FileVault / Core Storage (fvdeinfo, fvdemount)
      libvshadow              # Windows Volume Shadow Copies (vshadowinfo, vshadowmount)
      ntfs3g                  # NTFS user-space driver
      btrfs-progs             # Btrfs utilities
      xfsprogs                # XFS utilities
      dosfstools              # FAT utilities
      exfatprogs              # ExFAT utilities
      hfsprogs                # HFS+ check and info (fsck.hfsplus)
      udftools                # UDF (udfinfo, udflabel, pktsetup)
      nilfs-utils             # NILFS2 utilities and checkpoints
      jfsutils                # JFS utilities
      erofs-utils             # EROFS (dump.erofs, fsck.erofs, erofsfuse)
      squashfsTools           # unsquashfs, mksquashfs
      squashfuse              # Mount squashfs images without root
      bcachefs-tools          # bcachefs check, dump and show-super
      wimlib                  # Windows imaging files (.wim, .esd): list, extract, mount
      gocryptfs               # Encrypted directories (gocryptfs)
      fscrypt                 # ext4/f2fs native encryption (fscrypt)
      tpm2-tools              # TPM 2.0: sealed keys of a running system
      clevis                  # LUKS volumes bound to TPM or Tang

      # ------------------------------------------------------------------------
      # Memory Forensics
      # ------------------------------------------------------------------------
      volatility3             # Modern memory analysis framework
      volatility3-aliases     # Aliases: volatility3 and vol.py -> vol
      dwarf2json              # Volatility 3 ISF table generator
      avml                    # Linux memory acquisition (live systems, static)

      # ------------------------------------------------------------------------
      # RAID, NAS & Self-Encrypting Drives
      # ------------------------------------------------------------------------
      mdadm                   # Manual read-only md assembly (md, DDF, IMSM, Synology SHR)
      thin-provisioning-tools # LVM thin pools (QNAP)
      sedutil                 # TCG Opal locking state of self-encrypting drives

      # ------------------------------------------------------------------------
      # Logical, Mail, Database & Hypervisor Acquisition
      # ------------------------------------------------------------------------
      dfcollect               # Files, IMAP, Microsoft 365 mail and logs, Gmail, cloud, databases, provider deliveries
      acquire                 # Fox-IT forensic artifact collection from targets and images
      dissect                 # Fox-IT dissect tools: VMFS, VMDK, VHDX, volumes and targets
      libpff                  # PST/OST integrity check and export (pffinfo, pffexport)
      govc                    # VMware ESXi / vSphere snapshots and datastore downloads
      postgresql              # pg_dump, pg_dumpall, pg_basebackup, psql
      mariadb.client          # mariadb-dump and client for MySQL / MariaDB
      sqlcmd                  # Microsoft SQL Server client (COPY_ONLY backups)
      mongodb-tools           # mongodump
      age                     # Encrypt captured key material to the examiner
      minisign                # Sign reports and manifests

      # ------------------------------------------------------------------------
      # Artifacts, Windows Registry & Event Logs
      # ------------------------------------------------------------------------
      regripper               # Windows Registry hive artifact extractor
      chainsaw                # High-speed Windows event log (EVTX) hunter
      python3Packages.evtx    # Pure Python EVTX parser
      sqlitebrowser           # Visual SQLite database inspector
      sqlite                  # sqlite3 command-line shell
      jq                      # JSON (dfcollect output, manifests, logs)
      exiftool                # File metadata
      yara                    # Rule-based triage scanning
      yara-x                  # Next-generation YARA engine
      _7zz                    # 7-Zip (7zz), e.g. Velociraptor collections on KIT-OUT
      unzip                   # ZIP archives

      # ------------------------------------------------------------------------
      # Network Forensics, Recon & Remote Acquisition
      # ------------------------------------------------------------------------
      dfnet                   # Forensic network operations & MAC spoofer
      macchanger              # MAC address spoofing / faking
      networkmanager          # Includes nmtui (interactive network TUI)
      arp-scan                # Local ARP network device discovery
      fping                   # Rapid parallel network pinging
      ethtool                 # Ethernet speed / duplex / link diagnostics
      iperf3                  # Network bandwidth throughput testing
      cifs-utils              # SMB/CIFS filesystem tools (mount.cifs)
      samba                   # smbclient for Windows share browsing
      nfs-utils               # NFS client (mount.nfs)
      sshfs                   # FUSE mount remote directories over SSH
      rsync                   # Remote incremental file copying
      rclone                  # Multi-protocol remote storage sync (SFTP, S3, WebDAV)
      openiscsi               # iSCSI client for connecting remote SAN/NAS targets
      netcat                  # Raw network stream piping
      socat                   # Advanced bidirectional data relay
      pv                      # Pipe viewer (live MB/s rate and progress monitor)
      wireshark               # Packet inspection GUI
      tshark                  # Terminal Wireshark
      tcpdump                 # Network packet capture
      zeek                    # Network security behavioral analyzer
      tcpflow                 # Flow recorder
      ngrep                   # Network grep

      # ------------------------------------------------------------------------
      # Optical Media, NVMe & Hardware Acquisition
      # ------------------------------------------------------------------------
      dvdplusrwtools          # DVD/BD mastering and raw extraction
      cdrtools                # CD/DVD reading tools (readcd, cdda2wav)
      safecopy                # Resilient data rescue for damaged optical / flash media
      dfkit                   # Write and verify field-kit sticks (/etc/dfnix/fieldkit)
      f3                      # Fight Flash Fraud (detect fake capacity flash drives)
      nvme-cli                # NVMe health, namespaces, and vendor diagnostics
      hdparm                  # SATA drive parameters, security freeze & firmware info
      sdparm                  # SCSI/SAS disk parameter inspection
      sg3_utils               # Low-level SCSI generic command sender
      lsscsi                  # List SCSI/SATA/SAS bus topologies
      openseachest            # Seagate openSeaChest: SATA/SAS/NVMe info, SMART, logs
      gsmartcontrol           # Graphical SMART viewer
      blktrace                # Trace block I/O (e.g. show that no write reaches a blocked device)
      uhubctl                 # Switch power of USB hub ports (hung devices)
      ltfs                    # LTFS tapes: ltfs (mount; evidence: write-protect tab and `-o ro`), ltfsck, mkltfs
      mt-st                   # Tape drive control (mt)
      mtx                     # Tape changer control
      stenc                   # LTO tape drive encryption settings
      mbuffer                 # Buffered streaming to and from tape
      nwipe                   # Wipe target drives before use
      fio                     # Test a target drive's throughput and integrity
      ioping                  # Storage latency

      # ------------------------------------------------------------------------
      # Mobile & Firmware
      # ------------------------------------------------------------------------
      binwalk                 # Firmware extraction and analysis
      android-tools           # ADB & Fastboot for mobile extraction
      libimobiledevice        # iOS device communication utilities
      ifuse                   # Mount iOS device media and app containers
      ideviceinstaller        # List installed iOS apps
      scrcpy                  # Mirror an Android screen to document it

      # ------------------------------------------------------------------------
      # Hardware Triage & System Utilities
      # ------------------------------------------------------------------------
      smartmontools           # SMART disk health inspection
      parted                  # Partition editor
      gparted                 # Graphical partition editor (`gparted-root`)
      gparted-root            # Starts GParted as root on the session's display
      # Takes the place of gparted's own menu entry, which starts it through pkexec
      (lib.hiPrio (makeDesktopItem {
        name = "gparted";
        desktopName = "GParted";
        genericName = "Partition Editor";
        comment = "View and edit partition tables of target drives (runs as root)";
        exec = "gparted-root";
        icon = "gparted";
        categories = [ "System" "Utility" ];
        keywords = [ "partition" "disk" "gparted" "format" ];
      }))
      gpart                   # Guess lost partition tables
      fatresize               # Resize FAT16/FAT32
      gptfdisk                # GPT partition editor
      pciutils                # lspci
      usbutils                # lsusb
      dmidecode               # Hardware DMI/SMBIOS decoder
      lshw                    # Hardware listing with bus and storage topology
      hwinfo                  # Detailed hardware probe
      sysstat                 # iostat, sar, pidstat
      iotop                   # I/O per process
      ncdu                    # Disk usage browser
      tree                    # Directory trees
      dfinfo                  # Forensic system triage & fastfetch report exporter
      lsof                    # List open files
      file                    # File magic type identification
      ripgrep                 # Fast pattern searching
      tmux                    # Terminal multiplexer
      fastfetch               # System banner
      btop                    # Modern visual monitor
      yazi                    # Fast terminal file manager
    ];
  };
}
