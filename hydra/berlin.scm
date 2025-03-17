;; OS configuration for "berlin", the frontend of the compile farm
;; hosted at the MDC.
;; Copyright © 2016-2025 Ludovic Courtès <ludo@gnu.org>
;; Copyright © 2017-2024 Ricardo Wurmus <rekado@elephly.net>
;; Copyright © 2019, 2021 Julien Lepiller <julien@lepiller.eu>
;; Copyright © 2020, 2021 Florian Pelz <pelzflorian@pelzflorian.de>
;; Copyright © 2020, 2021 Mathieu Othacehe <othacehe@gnu.org>
;; Copyright © 2021 Tobias Geerinckx-Rice <me@tobias.gr>
;; Copyright © 2022, 2023, 2024 Maxim Cournoyer <maxim.cournoyer@gmail.com>
;; Copyright © 2023 Andreas Enge <andreas@enge.fr>
;; Copyright © 2023, 2025 Arun Isaac <arunisaac@systemreboot.net>
;; Released under the GNU GPLv3 or any later version.

(use-modules (gnu) (guix) (sysadmin services) (sysadmin people) (sysadmin dns)
             (sysadmin web)
             (guix git-download)
             (guix modules)
             ((guix utils) #:select (current-source-directory))
             ((guix build utils) #:select (find-files))
             (srfi srfi-1)
             (ice-9 match))
(use-service-modules avahi base databases dns linux
                     mcron monitoring networking admin
                     rsync shepherd ssh vpn web)
(use-package-modules admin base certs databases disk emacs linux mail monitoring
                     screen ssh tls tor vim package-management
                     version-control
                     web wget ci rsync
                     guile-xyz)

(define %sysadmins
  ;; The sysadmins.
  (list (sysadmin (name "ludo")
                  (full-name "Ludovic Courtès")
                  (ssh-public-key (local-file "keys/ssh/ludo.pub")))
        (sysadmin (name "rekado")
                  (full-name "Ricardo Wurmus")
                  (ssh-public-key (local-file "keys/ssh/rekado.pub")))
        (sysadmin (name "andreas")
                  (full-name "Andreas Enge")
                  (ssh-public-key (local-file "keys/ssh/andreas.pub")))
        (sysadmin (name "mbakke")
                  (full-name "Marius Bakke")
                  (ssh-public-key (local-file "keys/ssh/mbakke.pub")))
        (sysadmin (name "nckx")
                  (full-name "Tobias Geerinckx-Rice")
                  (ssh-public-key (local-file "keys/ssh/nckx.pub")))
        (sysadmin (name "mathieu")
                  (full-name "Mathieu Othacehe")
                  (ssh-public-key (local-file "keys/ssh/mathieu.pub")))
        (sysadmin (name "pimi")
                  (full-name "Mădălin Patrascu")
                  (ssh-public-key (local-file "keys/ssh/pimi.pub")))
        (sysadmin (name "janneke")
                  (full-name  "Jan (janneke) Nieuwenhuizen")
                  (ssh-public-key (local-file "keys/ssh/janneke.pub")))
        (sysadmin (name "cbaines")
                  (full-name "Christopher Baines")
                  (ssh-public-key (local-file "keys/ssh/cbaines.pub")))
        (sysadmin (name "lfam")
                  (full-name "Leo Famulari")
                  (ssh-public-key (local-file "keys/ssh/lfam.pub")))
        (sysadmin (name "maxim")
                  (full-name "Maxim Cournoyer")
                  (ssh-public-key (local-file "keys/ssh/maxim.pub")))
        (sysadmin (name "arunisaac")
                  (full-name "Arun Isaac")
                  (ssh-public-key (local-file "keys/ssh/arunisaac.pub")))
        (sysadmin (name "efraim")
                  (full-name "Efraim Flashner")
                  (ssh-public-key (local-file "keys/ssh/efraim.pub")))))

(include "nginx/berlin.scm")
(include "website.scm")


;;;
;;; Operating system.
;;;

(define %motd
  ;; Message of the day!
  (plain-file "motd"
              "\
   ░░░                                     ░░░
    ░░▒▒░░░░░░░░░               ░░░░░░░░░▒▒░░
     ░░▒▒▒▒▒░░░░░░░           ░░░░░░░▒▒▒▒▒░
         ░▒▒▒░░▒▒▒▒▒         ░░░░░░░▒▒░
               ░▒▒▒▒░       ░░░░░░
                ▒▒▒▒▒      ░░░░░░
                 ▒▒▒▒▒     ░░░░░
                 ░▒▒▒▒▒   ░░░░░    Welcome to berlin!
                  ▒▒▒▒▒   ░░░░░
                   ▒▒▒▒▒ ░░░░░
                   ░▒▒▒▒▒░░░░░
                    ▒▒▒▒▒▒░░░
                     ▒▒▒▒▒▒░

Best practices:

  1. Store everything in guix-maintenance.git.

  2. To reconfigure, use the latest Guix available and your personal,
     up-to-date copy of guix-maintenance, e.g. '~/src/guix-maintenance'.
     Use 'sudo' to reconfigure to leave traces.

  3. Notify guix-sysadmin@gnu.org when reconfiguring.

  4. Notify guix-sysadmin@gnu.org when something goes wrong.

  5. Notify ricardo.wurmus@mdc-berlin.de or rekado@elephly.net when the
     machine doesn't respond.  Only Ricardo has access to the serial console
     to reset the machine.

Happy hacking!\n"))

(define %multipath.conf
  (plain-file "multipath.conf"
              "\
defaults {
  user_friendly_names \"yes\"
  find_multipaths \"yes\"
}
blacklist {
  devnode \"!^(sd[a-z]|dasd[a-z]|nvme[0-9])\"
  device {
    vendor \".*\"
    product \".*\"
  }
}
# allow only Dell Compelent volumes
blacklist_exceptions {
  device {
    vendor \"COMPELNT\"
    product \"Compellent Vol\"
  }
}
devices {
  device {
    vendor \"COMPELNT\"
    product \"Compellent Vol\"
    path_grouping_policy \"group_by_prio\"
    failback \"immediate\"
    no_path_retry \"queue\"
  }
}
"))


(define %copy-kernel-and-initrd
  ;; The storage device where the root file system is is invisible to
  ;; GRUB.  Thus, copy the kernel and initrd to /boot, where GRUB will
  ;; be able to find them.
  (with-imported-modules '((guix build utils))
    #~(begin
        (use-modules (guix build utils))

        (for-each
         (lambda (file)
           (let ((target (string-append "/boot/@root/" file)))
             (format #t "copying '~a' to /boot/@root/~%" file)
             (mkdir-p (dirname target))
             (copy-recursively file target)))

         ;; /run/current-system/kernel is a profile.  The trick below
         ;; allows us to get at its actual directory name, which is
         ;; what 'grub.cfg' refers to.
         (list (dirname
                (canonicalize-path "/run/current-system/kernel/bzImage"))
               (dirname (canonicalize-path "/run/current-system/initrd")))))))


(define %build-node-key-directory
  ;; Directory containing the signing keys of build nodes.
  (string-append (current-source-directory) "/keys/guix/berlin"))

(define %build-node-keys
  ;; Signing keys of the build nodes.  The signing key of the head
  ;; node should be available so that it can use cached substitutes
  ;; that no longer exist in its store.
  (map (lambda (file)
         (local-file file (string-map (match-lambda
                                        (#\: #\-)
                                        (chr chr))
                                      (basename file))))
       (find-files %build-node-key-directory "\\.pub$")))


;;;
;;; Backups.
;;;

(define %rsync-modules-for-backup
  ;; Directories exported so they can be backed up on another machine on the
  ;; project's VPN.
  (list (rsync-module
         (name "web-pdf")
         (file-name "/srv/guix-pdfs"))
        (rsync-module
         (name "web-video")
         (file-name "/srv/videos"))
        (rsync-module
         (name "web-audio")
         (file-name "/srv/audio"))
        (rsync-module
         (name "web-cuirass")
         (file-name "/srv/cuirass-releases"))
        (rsync-module
         (name "web-cuirass-manual")
         (file-name "/srv/cuirass-manual"))
        (rsync-module
         (name "disarchive")
         (file-name "/gnu/disarchive"))
        (rsync-module
         (name "substitutes")
         (file-name "/var/cache/guix/publish"))
        (rsync-module
         (name "web-guix-hpc-videos")
         (file-name "/srv/guix-hpc-videos")
         (read-only? #f))))                ;videos are uploaded from bayfront


;;;
;;;  Btrfs pools.
;;;
;;; Large Btrfs partition on the MDC-provided SAN storage (100 TiB).
(define %btrfs-san-uuid "d5d1a040-7f2a-4c38-9a89-82f08866f6ec")

(define %common-btrfs-options '(("compress" . "zstd")
                                ("space_cache" . "v2")))

(define %btrfs-pool-san
  (file-system
    (device (uuid %btrfs-san-uuid))
    (mount-point "/mnt/btrfs-pool-san")
    (type "btrfs")
    (options (alist->file-system-options
              (cons '("subvolid" . "5")
                    %common-btrfs-options)))))

(define* (btrfs-subvolume-mount name mount-point
                                #:key (device-uuid %btrfs-san-uuid))
  "Return a file system to mount the Btrfs subvolume NAME at
MOUNT-POINT.  DEVICE-UUID can be provided to use a different Btrfs
file system than the default one hosted on the SAN storage."
  (file-system
    (device (uuid device-uuid))
    (mount-point mount-point)
    (create-mount-point? #t)
    (type "btrfs")
    (options (alist->file-system-options
              (cons (cons "subvol" name)
                    %common-btrfs-options)))))

(define btrfs-balance-job
  ;; Re-allocate chunks which are using less than 5% of their chunk
  ;; space, to regain Btrfs 'unallocated' space.  The usage is kept
  ;; low (5%) to minimize wear on the SSD.  Runs at 5 AM every 3 days.
  #~(job '(next-hour-from (next-day (range 1 31 3)) '(5))
         (lambda ()
           (system* #$(file-append btrfs-progs "/bin/btrfs")
                    "balance" "start" "-dusage=5" "/"))
         "btrfs-balance"))

(define btrfs-send-job
  ;; Take a snapshot of the substitutes, and send it to
  ;; hydra-guix-129.
  #~(job '(next-minute (range 0 60 10))
         #$(program-file
            "btrfs-send-publish"
            (with-imported-modules (source-module-closure
                                    '((guix build utils)))
              #~(begin
                  (use-modules (guix build utils)
                               (ice-9 ftw)
                               (ice-9 exceptions)
                               (ice-9 match)
                               (rnrs io simple)
                               (srfi srfi-1)
                               (srfi srfi-19)
                               (srfi srfi-26)
                               (srfi srfi-71))

                  (define %lock-file "/var/lock/mcron-btrfs-send-job.lock")
                  (define btrfs #$(file-append btrfs-progs "/bin/btrfs"))
                  (define %subvolume "/mnt/btrfs-pool-san/@publish")
                  (define %snapshots-dir "/mnt/btrfs-pool-san/snapshots/")

                  ;; TODO: Add non-overlapping job support to mcron
                  ;; itself, instead of this ad-hoc advisory lock
                  ;; based solution.
                  (define (call-with-advisory-lock file thunk)
                    (call-with-port (open-file file "r")
                      (lambda (lock)
                        (flock lock (logior LOCK_EX LOCK_NB))
                        (thunk))))

                  (define (snapshot-subvolume subvolume dest)
                    "Create a new snapshot of SUBVOLUME in DEST."
                    (let* ((subvolume-name (basename subvolume))
                           (timestamp (date->string
                                       (time-utc->date (current-time)) "~5"))
                           (snapshot-name (string-append subvolume-name "."
                                                         timestamp)))
                      (mkdir-p dest)
                      (with-directory-excursion dest
                        (invoke btrfs "subvolume" "snapshot" "-r"
                                subvolume snapshot-name))))

                  (define (prune-snapshots dir prefix preserve-count)
                    "Delete all but the PRESERVE-COUNT newest snapshots
found in DIR whose name match PREFIX."
                    (with-directory-excursion dir
                      (let* ((snapshots (scandir "." (cut string-prefix?
                                                          prefix <>)))
                             (old-snapshots (if (> (length snapshots)
                                                   preserve-count)
                                                (drop-right snapshots
                                                            preserve-count)
                                                '())))
                        ;; Only preserve the last two snapshots.
                        (for-each (cut invoke btrfs "subvolume" "delete" <>)
                                  old-snapshots))))

                  (define* (get-latest-snapshots dir prefix)
                    "Return two values: the latest snapshot and its parent, if available."
                    (with-directory-excursion dir
                      (let ((snapshots (scandir "." (cut string-prefix?
                                                         prefix <>))))
                        (match snapshots
                          ((head ... parent latest)
                           (values latest parent))
                          ((latest)
                           (values latest #f))))))

                  (define* (send-snapshot file #:key parent
                                          pipe)
                    "Send the snapshot FILE, a file name, to the output PIPE.
An incremental send is attempted if a PARENT snapshot is provided."
                    ;; Send the snapshot to the remote server (hydra).
                    (format #t "TODO: send snapshot to hydra-guix-129~%"))

                  ;; Create the lock file if it doesn't exist.
                  (unless (file-exists? %lock-file)
                    (mkdir-p (dirname %lock-file))
                    (call-with-output-file %lock-file (const #t)))

                  (guard (ex ((eq? 'system-error (exception-kind ex))
                              (match (exception-args ex)
                                (("flock" _ _ (11))
                                 (format #t "btrfs-send job already running~%")))))
                    (call-with-advisory-lock
                     %lock-file
                     (lambda _
                       (define subvolume-name (basename %subvolume))
                       (snapshot-subvolume %subvolume %snapshots-dir)
                       (prune-snapshots %snapshots-dir subvolume-name 2)
                       (let ((snapshot parent (get-latest-snapshots
                                               %snapshots-dir subvolume-name)))
                         (send-snapshot snapshot #:parent parent
                                        #:pipe #f))))))))))

(define rsync-debbugs-job
  #~(job '(next-minute (range 1 60 5))
         (lambda _
           (system* (string-append #$rsync "/bin/rsync")
                    "--delete" "-av"
                    "--timeout=120"     ;2 minutes
                    "--password-file=/root/secrets/var-lib-debbugs.rsync"
                    "debbugs-var@debbugs.gnu.org::var-lib-debbugs"
                    "/var/mumi/data/"))
         "Rsync Debbugs data"))

(define (anonip-service file)
  (service anonip-service-type
           (anonip-configuration
            (input (format #false "/var/run/anonip/~a" file))
            (output (format #false "/var/log/anonip/~a" file)))))

(define %anonip-log-files
  ;; List of files handled by Anonip
  '("http.access.log"
    "https.access.log"
    "disarchive.access.log"
    "dump-guix-gnu-org.https.access.log"
    "qualif.access.log"
    "bootstrappable.access.log"
    "bootstrappable.https.access.log"
    "workflows-guix-info.access.log"
    "workflows-guix-info.https.access.log"
    "issues-guix-gnu-org.https.access.log"))

(define (log-file->anonip-service-name file)
  "Return the name of the Anonip service handling FILE, a log file."
  (symbol-append 'anonip-/var/log/anonip/ (string->symbol file)))


(operating-system
  (host-name "berlin.guix.gnu.org")
  (timezone "Europe/Berlin")
  (locale "en_US.utf8")

  (name-service-switch %mdns-host-lookup-nss)
  ;; Allow access through the serial console at 141.80.167.201; the
  ;; management interface can only be accessed through selected
  ;; servers within the MDC campus network.
  (kernel-arguments '("console=tty0"
                      "console=ttyS0,115200"))

  ;; The Dell server need these kernel modules for the
  ;; RAID controller.
  (initrd-modules (append (list "megaraid_sas" "scsi_transport_sas"
                                "mpt3sas" "libsas"
                                ;; Suggested by 'guix system init' for
                                ;; the SAN storage.
                                "qla2xxx")
                          %base-initrd-modules))

  ;; Show the GRUB menu on the serial interface.
  (bootloader (bootloader-configuration
               (bootloader grub-efi-bootloader)
               (targets '("/boot/efi"))
               (terminal-inputs '(serial))
               (terminal-outputs '(serial))))

  (file-systems (cons*
                 (file-system
                   (mount-point "/boot")
                   (device (uuid "67498a2f-3e32-4e8c-96a5-8a4844ea229c")) ;/dev/sdg3
                   (type "ext4"))
                 (file-system
                   (mount-point "/boot/efi")
                   (device (uuid "43AE-6859" 'fat)) ;/dev/sdg2
                   (type "vfat"))
                 %btrfs-pool-san        ;for convenience
                 ;; The root subvolume contains 'secrets' a directory
                 ;; for storing secrets in files.
                 (btrfs-subvolume-mount "@root" "/")
                 (btrfs-subvolume-mount "@cache" "/var/cache")
                 (btrfs-subvolume-mount "@home" "/home")
                 (btrfs-subvolume-mount "@publish" "/var/cache/guix/publish")
                 %base-file-systems))

  ;; Local admin account for MDC maintenance.
  (users (cons (user-account
                (name "bi-admin")
                (comment "Local admin")
                (group "users")
                (supplementary-groups '("wheel"))
                (home-directory "/home/bi-admin"))
               %base-user-accounts))

  (packages (cons* certbot emacs wget iptables
                   jnettop openssh rsync screen strace
                   ;; This is for git-receive-pack et al
                   git-minimal
                   ;; This is for the mumi mailer
                   msmtp
                   ;; This is for bypassing the firewall...
                   torsocks
                   ;; This is for a redundant connection to the SAN
                   multipath-tools
                   %base-packages))

  (services (cons*
             (simple-service 'copy-kernel+initrd-to-/boot
                             activation-service-type
                             %copy-kernel-and-initrd)
             (simple-service 'etc-multipath.conf
                             etc-service-type
                             (list `("multipath.conf" ,%multipath.conf)))

             (service static-networking-service-type
                      (list (static-networking
                             (addresses
                              (list
                               ;; Connection to the DMZ for public access
                               ;; This is a 10G port.
                               (network-address
                                (device "eno2")
                                (value "141.80.181.40/24"))
                               ;; Connection to build nodes
                               (network-address
                                (device "eno1")
                                (value "141.80.167.131/26"))
                               ;; Connection to maintenance network
                               (network-address
                                (device "eno4")
                                (value "141.80.167.253/26"))))
                             (routes
                              (list (network-route
                                     (destination "default")
                                     (gateway "141.80.181.1")))))))

             ;; Allow login over serial console.
             (service agetty-service-type
                      (agetty-configuration
                       (tty "ttyS0")
                       (baud-rate "115200")))

             ;; Discover substitute servers.
             (service avahi-service-type
                      (avahi-configuration (debug? #t)))

             ;; Don't let greedy processes put the machine to its knees.
             (service earlyoom-service-type)

             ;; Periodically populate the Disarchive database.  Store it
             ;; under /gnu, which is the big drive; talk directly to the
             ;; local Cuirass instance.
             (service disarchive-service-type
                      (disarchive-configuration
                       (directory "/gnu/disarchive")
                       (cuirass-url "http://localhost:8081")))

             ;; Rsync service for backup purposes.  Listen only the VPN
             ;; address.
             (service rsync-service-type
                      (rsync-configuration
                       (address "10.0.0.1")
                       (modules %rsync-modules-for-backup)))

             ;; DNS
             (service knot-service-type
                      (knot-configuration
                       (zones (list (knot-zone-configuration
                                     (domain "guix.gnu.org")
                                     (master '("bayfront-master"))
                                     (acl '("notify-allow")))))
                       (acls (list (knot-acl-configuration
                                    (id "notify-allow")
                                    (address (list bayfront-ip4))
                                    (action '(notify)))))
                       (remotes (list (knot-remote-configuration
                                       (id "bayfront-master")
                                       (address (list bayfront-ip4)))))))

             ;; Monitoring
             (service prometheus-node-exporter-service-type)

             (service zabbix-agent-service-type)
             (service zabbix-server-service-type
                      (zabbix-server-configuration
                       (include-files '("/root/zabbix-pass"))
                       (extra-options "AlertScriptsPath=/root/zabbix-alert-scripts\n")))
             (service zabbix-front-end-service-type
                      (zabbix-front-end-configuration
                       (nginx (list %zabbix-nginx-server
                                    %zabbix-nginx-local-server))
                       (db-secret-file "/root/zabbix-front-end-secrets")))

             ;; For the Cuirass (and Zabbix) database.  It was created by
             ;; manually following the instructions here:
             ;; https://www.zabbix.com/documentation/3.0/manual/appendix/install/db_scripts
             (service postgresql-service-type
                      (postgresql-configuration
                       (postgresql postgresql-15)
                       (config-file
                        (postgresql-config-file

                         ;; Log 'auto_explain' output to /var/log, not syslog.
                         (log-destination "stderr")

                         (extra-config
                          '(("max_connections" 200)

                            ;; Automatically log and explain queries that
                            ;; take a long time.
                            ("session_preload_libraries" "auto_explain")
                            ("auto_explain.log_min_duration" "5000ms")
                            ("logging_collector" #t)
                            ("log_directory" "/var/log/postgresql")

                            ;; Default working memory set is 4 MiB; increase
                            ;; it.
                            ("work_mem" "500MB")

                            ;; Number of concurrent I/O operations: we're
                            ;; using an SSD, so we can do more than the
                            ;; default.
                            ("effective_io_concurrency" 100)

                            ;; Random reads are not necessarily slower than
                            ;; sequential reads since on an SSD, hence this
                            ;; value.
                            ("random_page_cost" 1.0)

                            ;; Vacuum more frequently than the default.
                            ("autovacuum_vacuum_scale_factor" 0.02)
                            ("autovacuum_vacuum_cost_limit" 2000)))))))
             (service postgresql-role-service-type)

             (service ntp-service-type)

             ;; Make SSH and ci.guix available over Tor.
             (tor-hidden-service "http"
                                 '((22 "127.0.0.1:22")
                                   (80 "127.0.0.1:80")
                                   (443 "127.0.0.1:443")))

             ;; Onion service for the web site.
             (tor-hidden-service "guix.gnu.org"
                                 '((80 "127.0.0.1:80")
                                   (443 "127.0.0.1:443")))

             (service tor-service-type)

             (service nginx-service-type
                      (nginx-configuration
                       (inherit %nginx-configuration)

                       ;; Have the nginx shepherd service depend on the
                       ;; Anonip services so that the writing end of the
                       ;; logs, handled by Anonip, is ready when nginx starts
                       ;; running.
                       (shepherd-requirement
                        (map log-file->anonip-service-name
                             %anonip-log-files))))

             (service mumi-service-type
                      (mumi-configuration
                       ;; The mailer is broken again.  No pretty bug report
                       ;; like <https://issues.guix.gnu.org/49295>, but it's
                       ;; broken.
                       (mailer? #f)
                       (sender "issues.guix.gnu.org@elephly.net")
                       (smtp "sendmail:///var/mumi/mumi-mailer")
                       (packages
                        (list (mumi-package-configuration
                               (name "guile")
                               (display-name "Guile")
                               (debbugs-packages (list "guile"))
                               (bug-email-address "bug-guile@gnu.org"))
                              (mumi-package-configuration
                               (name "guix")
                               (display-name "Guix")
                               (debbugs-packages (list "guix" "guix-patches"))
                               (bug-email-address "bug-guix@gnu.org")
                               (patch-email-address "guix-patches@gnu.org")
                               ;; These file tags reflect the Guix team
                               ;; structure as described in etc/teams.scm of the
                               ;; Guix git repo. FIXME: Automate keeping this in
                               ;; sync.
                               (file-tags '(("team-documentation"
                                             "\\.texi$"
                                             "^doc/build.scm$"
                                             "^gnu/system/examples/bare-bones.tmpl$"
                                             "^gnu/system/examples/lightweight-desktop.tmpl$"
                                             "^gnu/system/examples/desktop.tmpl$")
                                            ("team-zig"
                                             "^gnu/packages/zig.scm$"
                                             "^gnu/packages/zig-xyz.scm$"
                                             "^guix/build/zig-build-system.scm$"
                                             "^guix/build-system/zig.scm$")
                                            ("team-python"
                                             "^gnu/packages/django.scm$"
                                             "^gnu/packages/jupyter.scm$"
                                             "^gnu/packages/python(-.+|)\\.scm$"
                                             "^gnu/packages/sphinx.scm$"
                                             "^gnu/packages/tryton.scm$"
                                             "^guix/build/pyproject-build-system.scm$"
                                             "^guix/build-system/pyproject.scm$"
                                             "^guix/build/python-build-system.scm$"
                                             "^guix/build-system/python.scm$"
                                             "^guix/import/pypi.scm$"
                                             "^guix/scripts/import/pypi.scm$"
                                             "^tests/pypi.scm$")
                                            ("team-localization"
                                             "^gnu/packages/anthy.scm$"
                                             "^gnu/packages/fcitx5.scm$"
                                             "^gnu/packages/fcitx.scm$"
                                             "^gnu/packages/fonts.scm$"
                                             "^gnu/packages/ibus.scm$")
                                            ("team-mozilla"
                                             "^gnu/build/icecat-extension.scm$"
                                             "^gnu/packages/browser-extensions.scm$"
                                             "^gnu/packages/gnuzilla.scm$"
                                             "^gnu/packages/librewolf.scm$"
                                             "^gnu/packages/tor-browsers.scm$")
                                            ("team-home"
                                             "^(gnu|guix/scripts)/home(\\.scm$|/)"
                                             "^tests/guix-home.sh$"
                                             "^tests/home-import.scm$"
                                             "^tests/home-services.scm$")
                                            ("team-bootstrap"
                                             "^gnu/packages/commencement.scm$"
                                             "^gnu/packages/mes.scm$")
                                            ("team-core"
                                             "^guix/avahi.scm$"
                                             "^guix/base16.scm$"
                                             "^guix/base32.scm$"
                                             "^guix/base64.scm$"
                                             "^guix/bzr-download.scm$"
                                             "^guix/cache.scm$"
                                             "^guix/channels.scm$"
                                             "^guix/ci.scm$"
                                             "^guix/colors.scm$"
                                             "^guix/combinators.scm$"
                                             "^guix/config.scm$"
                                             "^guix/cpio.scm$"
                                             "^guix/cpu.scm$"
                                             "^guix/cve.scm$"
                                             "^guix/cvs-download.scm$"
                                             "^guix/deprecation.scm$"
                                             "^guix/derivations.scm$"
                                             "^guix/describe.scm$"
                                             "^guix/diagnostics.scm$"
                                             "^guix/discovery.scm$"
                                             "^guix/docker.scm$"
                                             "^guix/download.scm$"
                                             "^guix/elf.scm$"
                                             "^guix/ftp-client.scm$"
                                             "^guix/gexp.scm$"
                                             "^guix/git-authenticate.scm$"
                                             "^guix/git-download.scm$"
                                             "^guix/git.scm$"
                                             "^guix/glob.scm$"
                                             "^guix/gnu-maintenance.scm$"
                                             "^guix/gnupg.scm$"
                                             "^guix/grafts.scm$"
                                             "^guix/graph.scm$"
                                             "^guix/hash.scm$"
                                             "^guix/hg-download.scm$"
                                             "^guix/http-client.scm$"
                                             "^guix/i18n.scm$"
                                             "^guix/inferior.scm$"
                                             "^guix/ipfs.scm$"
                                             "^guix/least-authority.scm$"
                                             "^guix/licenses.scm$"
                                             "^guix/lint.scm$"
                                             "^guix/man-db.scm$"
                                             "^guix/memoization.scm$"
                                             "^guix/modules.scm$"
                                             "^guix/monad-repl.scm$"
                                             "^guix/monads.scm$"
                                             "^guix/narinfo.scm$"
                                             "^guix/nar.scm$"
                                             "^guix/openpgp.scm$"
                                             "^guix/packages.scm$"
                                             "^guix/pki.scm$"
                                             "^guix/platform.scm$"
                                             "^guix/profiles.scm$"
                                             "^guix/profiling.scm$"
                                             "^guix/progress.scm$"
                                             "^guix/quirks.scm$"
                                             "^guix/read-print.scm$"
                                             "^guix/records.scm$"
                                             "^guix/remote.scm$"
                                             "^guix/repl.scm$"
                                             "^guix/search-paths.scm$"
                                             "^guix/self.scm$"
                                             "^guix/serialization.scm$"
                                             "^guix/sets.scm$"
                                             "^guix/ssh.scm$"
                                             "^guix/status.scm$"
                                             "^guix/store.scm$"
                                             "^guix/substitutes.scm$"
                                             "^guix/svn-download.scm$"
                                             "^guix/swh.scm$"
                                             "^guix/tests.scm$"
                                             "^guix/transformations.scm$"
                                             "^guix/ui.scm$"
                                             "^guix/upstream.scm$"
                                             "^guix/utils.scm$"
                                             "^guix/workers.scm$" "^guix/platforms/" "^guix/scripts/"
                                             "^guix/store/")
                                            ("team-core-packages"
                                             "^gnu/packages/base.scm$"
                                             "^gnu/packages/bootstrap.scm$"
                                             "^gnu/packages/commencement.scm$"
                                             "^gnu/packages/cross-base.scm$"
                                             "^gnu/packages/gcc.scm$"
                                             "^gnu/packages/guile.scm$"
                                             "^gnu/packages/ld-wrapper.in$"
                                             "^gnu/packages/make-bootstrap.scm$"
                                             "^gnu/packages/multiprecision.scm$"
                                             "^guix/build/gnu-build-system.scm$"
                                             "^guix/build/utils.scm$"
                                             "^guix/build-system/gnu.scm$")
                                            ("team-telephony"
                                             "^gnu/build/jami-service.scm$"
                                             "^gnu/packages/jami.scm$"
                                             "^gnu/packages/linphone.scm$"
                                             "^gnu/packages/telephony.scm$"
                                             "^gnu/services/telephony.scm$"
                                             "^gnu/tests/data/jami-dummy-account.dat$"
                                             "^gnu/tests/telephony.scm$"
                                             "^tests/services/telephony.scm$")
                                            ("team-tex"
                                             "^gnu/packages/tex.scm$"
                                             "^gnu/packages/texlive.scm$"
                                             "^guix/build/texlive-build-system.scm$"
                                             "^guix/build-system/texlive.scm$"
                                             "^guix/import/texlive.scm$"
                                             "^guix/scripts/import/texlive.scm$"
                                             "^tests/texlive.scm$")
                                            ("team-kernel"
                                             "^gnu/build/linux-modules.scm$"
                                             "^gnu/packages/linux.scm$"
                                             "^gnu/tests/linux-modules.scm$"
                                             "^guix/build/linux-module-build-system.scm$"
                                             "^guix/build-system/linux-module.scm$")
                                            ("team-sugar"
                                             "^gnu/packages/sugar.scm$")
                                            ("team-ruby"
                                             "^gnu/packages/ruby.scm$"
                                             "^guix/build/ruby-build-system.scm$"
                                             "^guix/build-system/ruby.scm$"
                                             "^guix/import/gem.scm$"
                                             "^guix/scripts/import/gem.scm$"
                                             "^tests/gem.scm$")
                                            ("team-embedded"
                                             "^gnu/packages/bootloaders.scm$"
                                             "^gnu/packages/firmware.scm$")
                                            ("team-r"
                                             "^gnu/packages/bioconductor.scm$"
                                             "^gnu/packages/cran.scm$"
                                             "^guix/build/r-build-system.scm$"
                                             "^guix/build-system/r.scm$"
                                             "^guix/import/cran.scm$"
                                             "^guix/scripts/import/cran.scm$"
                                             "^tests/cran.scm$")
                                            ("team-hurd"
                                             "^gnu/system/hurd.scm$"
                                             "^gnu/system/images/hurd.scm$"
                                             "^gnu/build/hurd-boot.scm$"
                                             "^gnu/services/hurd.scm$"
                                             "^gnu/packages/hurd.scm$")
                                            ("team-julia"
                                             "^gnu/packages/julia(-.+|)\\.scm$"
                                             "^guix/build/julia-build-system.scm$"
                                             "^guix/build-system/julia.scm$")
                                            ("team-gnome"
                                             "^gnu/packages/glib.scm$"
                                             "^gnu/packages/gstreamer.scm$"
                                             "^gnu/packages/gtk.scm$"
                                             "^gnu/packages/gnome.scm$"
                                             "^gnu/packages/gnome-xyz.scm$"
                                             "^gnu/packages/webkit.scm$"
                                             "^gnu/services/desktop.scm$"
                                             "^guix/build/glib-or-gtk-build-system.scm$"
                                             "^guix/build/meson-build-system.scm$")
                                            ("team-go"
                                             "^gnu/packages/configuration-management.scm$"
                                             "^gnu/packages/golang(-.+|)\\.scm$$"
                                             "^gnu/packages/syncthing.scm$"
                                             "^gnu/packages/terraform.scm$"
                                             "^guix/build-system/go.scm$"
                                             "^guix/build/go-build-system.scm$"
                                             "^guix/import/go.scm$"
                                             "^guix/scripts/import/go.scm$"
                                             "^tests/go.scm$")
                                            ("team-games"
                                             "^gnu/packages/emulators.scm$"
                                             "^gnu/packages/games.scm$"
                                             "^gnu/packages/game-development.scm$"
                                             "^gnu/packages/minetest.scm$"
                                             "^gnu/packages/esolangs.scm$"
                                             "^gnu/packages/motti.scm$"
                                             "^guix/build/minetest-build-system.scm$")
                                            ("team-translations" "^etc/news.scm$" "^po/")
                                            ("team-xfce" "^gnu/packages/xfce.scm$")
                                            ("team-emacs"
                                             "^gnu/packages/aux-files/emacs/guix-emacs.el$"
                                             "^gnu/packages/emacs(-.+|)\\.scm$"
                                             "^gnu/packages/tree-sitter.scm$"
                                             "^guix/build/emacs-build-system.scm$"
                                             "^guix/build/emacs-utils.scm$"
                                             "^guix/build-system/emacs.scm$"
                                             "^guix/import/elpa.scm$"
                                             "^guix/scripts/import/elpa.scm$"
                                             "^tests/elpa.scm$")
                                            ("team-science"
                                             "^gnu/packages/algebra.scm$"
                                             "^gnu/packages/astronomy.scm$"
                                             "^gnu/packages/geo.scm$"
                                             "^gnu/packages/chemistry.scm$"
                                             "^gnu/packages/maths.scm$")
                                            ("team-lisp"
                                             "^gnu/packages/lisp(-.+|)\\.scm$"
                                             "^guix/build/asdf-build-system.scm$"
                                             "^guix/build/lisp-utils.scm$"
                                             "^guix/build-system/asdf.scm$")
                                            ("team-racket"
                                             "^gnu/packages/chez.scm$"
                                             "^gnu/packages/racket.scm$")
                                            ("team-rust"
                                             "^gnu/packages/(crates|rust)(-.+|)\\.scm$"
                                             "^gnu/packages/sequoia.scm$"
                                             "^guix/build/cargo-build-system.scm$"
                                             "^guix/build/cargo-utils.scm$"
                                             "^guix/build-system/cargo.scm$"
                                             "^guix/import/crate.scm$"
                                             "^guix/scripts/import/crate.scm$"
                                             "^tests/crate.scm$")
                                            ("team-reproduciblebuilds"
                                             "^gnu/packages/diffoscope.scm$")
                                            ("team-lxqt"
                                             "^gnu/packages/lxqt.scm$")
                                            ("team-audio"
                                             "^gnu/packages/audio.scm$")
                                            ("team-qt"
                                             "^gnu/packages/qt.scm$"
                                             "^guix/build-system/qt.scm$"
                                             "^guix/build/qt-build-system.scm$"
                                             "^guix/build/qt-utils.scm$")
                                            ("team-sysadmin"
                                             "^gnu/packages/admin.scm$"
                                             "^gnu/packages/acl.scm$"
                                             "^gnu/packages/adns.scm$"
                                             "^gnu/packages/antivirus.scm$"
                                             "^gnu/packages/apparmor.scm$"
                                             "^gnu/packages/authentication.scm$"
                                             "^gnu/packages/cluster.scm$"
                                             "^gnu/packages/configuration-management$"
                                             "^gnu/packages/databases.scm$"
                                             "^gnu/packages/distributed.scm$"
                                             "^gnu/packages/dns.scm$"
                                             "^gnu/packages/high-availability.scm$"
                                             "^gnu/packages/kerberos.scm$"
                                             "^gnu/packages/logging.scm$"
                                             "^gnu/packages/monitoring.scm$"
                                             "^gnu/packages/nfs.scm$"
                                             "^gnu/packages/openldap.scm$"
                                             "^gnu/packages/openstack.scm$"
                                             "^gnu/packages/prometheus.scm$"
                                             "^gnu/packages/selinux.scm$"
                                             "^gnu/packages/storage.scm$"
                                             "^gnu/packages/task-runners.scm$"
                                             "^gnu/packages/terraform.scm$"
                                             "^gnu/packages/virtualization.scm$")
                                            ("team-installer"
                                             "^gnu/installer(\\.scm$|/)")
                                            ("team-java"
                                             "^gnu/packages/java(-.+|)\\.scm$"
                                             "^gnu/packages/maven(-.+|)\\.scm$"
                                             "^guix/build/ant-build-system.scm$"
                                             "^guix/build/java-utils.scm$"
                                             "^guix/build/maven-build-system.scm$" "^guix/build/maven/"
                                             "^guix/build-system/ant.scm$"
                                             "^guix/build-system/maven.scm$")
                                            ("team-haskell"
                                             "^gnu/packages/dhall.scm$"
                                             "^gnu/packages/haskell(-.+|)\\.scm$"
                                             "^gnu/packages/purescript.scm$"
                                             "^guix/build/haskell-build-system.scm$"
                                             "^guix/build-system/haskell.scm$"
                                             "^guix/import/cabal.scm$"
                                             "^guix/import/hackage.scm$"
                                             "^guix/import/stackage.scm$"
                                             "^guix/scripts/import/hackage.scm$")
                                            ("team-ocaml"
                                             "^gnu/packages/ocaml.scm$"
                                             "^gnu/packages/coq.scm$"
                                             "^guix/build/ocaml-build-system.scm$"
                                             "^guix/build/dune-build-system.scm$"
                                             "^guix/build-system/ocaml.scm$"
                                             "^guix/build-system/dune.scm$"
                                             "^guix/import/opam.scm$"
                                             "^guix/scripts/import/opam.scm$"
                                             "^tests/opam.scm$"))))
                              (mumi-package-configuration
                               (name "mumi")
                               (debbugs-packages (list "mumi"))
                               (bug-email-address "bug-mumi@gnu.org"))
                              (mumi-package-configuration
                               (name "skribilo")
                               (debbugs-packages (list "skribilo"))
                               (bug-email-address "skribilo-bugs@nongnu.org"))))))
             ;; For the Mumi mailer queue
             (service redis-service-type)

             ;; Mirroring the Savannah Guix repo on Codeberg.
             (service guix-mirror-service-type)

             ;; Guix CRAN and Bioconductor channel updater
             (service guix-cran-service-type)
             (service guix-bioc-service-type)

             ;; Stop Cuirass when disk space is low.
             (service disk-space-watchdog-service-type
                      (list (* 500 GiB) (* 50 GiB)))

             ;; VPN connection to the remote build nodes.
             (service wireguard-service-type
                      (wireguard-configuration
                       (addresses (list "10.0.0.1/32"))
                       (peers
                        (list
                         (wireguard-peer
                          (name "overdrive1")
                          (public-key "m2qys8ATAKUTT8YNUM3OmnJnw1lYm5GHpUA42/l1Qz8=")
                          (allowed-ips '("10.0.0.3/32")))
                         (wireguard-peer
                          (name "dover")
                          (public-key "g7Hx3iojVXZTLNqNyr2MlY7UzL60Pc91jM0TtthM7gg=")
                          (allowed-ips '("10.0.0.4/32")))
                         (wireguard-peer
                          (name "guix-x15")
                          (public-key "pM7dAWXJ35isIDJA3OpbR2YG1Pk3MI9VTlP5ELAeQkM=")
                          (allowed-ips '("10.0.0.5/32")))
                         (wireguard-peer
                          (name "guix-x15b")
                          (public-key "cwRqmMc8IPAHxFCGIt1WcnJnoWJcefcTXte2vMNi6Wo=")
                          (allowed-ips '("10.0.0.6/32")))
                         (wireguard-peer
                          (name "guixp9")
                          (public-key "4jflGVC+6ee1jsXR/6GgBKjxzw4T4WIwYiMhj/lYQTE=")
                          (allowed-ips '("10.0.0.7/32")))
                         (wireguard-peer
                          (name "pankow")
                          (public-key "BVfQ20Hh+3WSr5esDaXcoM6T7F809iPuGNSpeD1Qd3I=")
                          (allowed-ips '("10.0.0.8/32")))
                         (wireguard-peer
                          (name "kreuzberg")
                          (public-key "f9WGJTXp8bozJb0KxePjkOclF5pJUy1AomHWJHy80y4=")
                          (allowed-ips '("10.0.0.9/32")))
                         (wireguard-peer
                          (name "grunewald")
                          (public-key "icqpTshydmh1TW43YDMRS+dpb8ND6iVy6vLlfwtlGSk=")
                          (allowed-ips '("10.0.0.10/32")))
                         (wireguard-peer
                          (name "bayfront")
                          (public-key "/oydkAV1bep1JRQ/JRO+tEuybwtwczYlidSP97CnDwI=")
                          (allowed-ips '("10.0.0.11/32")))
                         (wireguard-peer
                          (name "jade")
                          (public-key "FEFR3NX+DfkrsTHpgECvzW/M/0D8V4bVtCEEzQ5naww=")
                          (allowed-ips '("10.0.0.12/32")))
                         (wireguard-peer
                          (name "sjd-p9")
                          (public-key "JESZIT1RikNQ+xM1a18pXGvZQoZ3vmVkNA+w/qx1Bzs=")
                          (allowed-ips '("10.0.0.13/32")))
                         (wireguard-peer
                          (name "lieserl")
                          (public-key "CeRd0ZKjlyMDSMbSes1UQ43lADxWX2X8dS/VFo9qej8=")
                          (allowed-ips '("10.0.0.14/32")))))))

             (append
              (map anonip-service %anonip-log-files)
              (website-services)
              (modify-services
                  (frontend-services %sysadmins
                                     #:authorized-keys %build-node-keys

                                     ;; Get substitutes from our local 'guix
                                     ;; publish' cache.
                                     #:substitute-urls '("http://ci.guix.gnu.org")

                                     ;; Make sure we get enough build users.
                                     #:build-accounts-to-max-jobs-ratio 5

                                     #:gc-threshold #f
                                     #:systems '("x86_64-linux" "i686-linux"
                                                 "aarch64-linux"
                                                 "powerpc64le-linux")
                                     #:motd %motd
                                     #:publish-workers 8
                                     #:max-jobs 20)
                (mcron-service-type
                 config => (mcron-configuration
                            (inherit config)
                            (jobs (cons* btrfs-balance-job
                                         btrfs-send-job
                                         rsync-debbugs-job
                                         (mcron-configuration-jobs
                                          config))))))))))
