;; OS configuration for bayfront, the frontend of the compile farm.

(use-modules (gnu) (guix) (guix packages) (guix git)
             (sysadmin people) (sysadmin services)
             (sysadmin dns) (sysadmin web))
(use-service-modules admin base certbot cuirass dns networking shepherd web
                     monitoring ssh)
(use-package-modules admin certs ci linux ssh tls vim package-management web wget)

(define %sysadmins
  ;; The sysadmins.
  (list (sysadmin (name "andreas")
                  (full-name "Andreas Enge")
                  (ssh-public-key (local-file "keys/ssh/andreas.pub")))
        (sysadmin (name "marusich")
                  (full-name "Chris Marusich")
                  (ssh-public-key (local-file "keys/ssh/marusich.pub"))
                  (restricted? #t))
        (sysadmin (name "cbaines")
                  (full-name "Christopher Baines")
                  (ssh-public-key (local-file "keys/ssh/cbaines.pub")))
        (sysadmin (name "dannym")
                  (full-name "Danny Milosavljevic")
                  (ssh-public-key (local-file "keys/ssh/dannym.pub"))
                  (restricted? #t))
        (sysadmin (name "efraim")
                  (full-name "Efraim Flashner")
                  (ssh-public-key (local-file "keys/ssh/efraim.pub"))
                  (restricted? #t))
        (sysadmin (name "kuba")
                  (full-name "Jakub Kądziołka")
                  (ssh-public-key (local-file "keys/ssh/kuba.pub"))
                  (restricted? #t))
        (sysadmin (name "roptat")
                  (full-name "Julien Lepiller")
                  (ssh-public-key (local-file "keys/ssh/roptat.pub"))
                  (restricted? #t))
        (sysadmin (name "ludo")
                  (full-name "Ludovic Courtès")
                  (ssh-public-key (local-file "keys/ssh/ludo.pub")))
        (sysadmin (name "rekado")
                  (full-name "Ricardo Wurmus")
                  (ssh-public-key (local-file "keys/ssh/rekado.pub")))
        (sysadmin (name "mathieu")
                  (full-name "Mathieu Othacehe")
                  (ssh-public-key (local-file "keys/ssh/mathieu.pub")))

        ;; Not a sysadmin in any sense, but has access for the length of their
        ;; Outreachy internship to speed up their work.  nckx will help them.
        (sysadmin (name "raghavgururajan")
                  (full-name "Raghav Gururajan")
                  (ssh-public-key (local-file "keys/ssh/raghavgururajan.pub"))
                  (restricted? #t))
        (sysadmin (name "nckx")
                  (full-name "Tobias Geerinckx-Rice")
                  (ssh-public-key (local-file "keys/ssh/nckx.pub")))))

(define %nginx-config
  ;; Our nginx configuration directory.  It expects 'guix publish' to be
  ;; running on port 3000.
  (computed-file "nginx-config"
                 (with-imported-modules '((guix build utils))
                   #~(begin
                       (use-modules (guix build utils))

                       (mkdir #$output)
                       (chdir #$output)
                       (symlink #$(local-file "nginx/bayfront.conf")
                                "bayfront.conf")
                       (copy-file #$(local-file
                                     "nginx/bayfront-locations.conf")
                                  "bayfront-locations.conf")
                       (copy-file #$(local-file
                                     "nginx/guix-hpc-locations.conf")
                                  "guix-hpc-locations.conf")
                       (copy-file #$(local-file
                                     "nginx/guix-hpc-inria-locations.conf")
                                  "guix-hpc-inria-locations.conf")))))

(define %nginx-deploy-hook
  ;; Hook that restarts nginx when a new certificate is deployed.
  (program-file "nginx-deploy-hook"
                #~(let ((pid (call-with-input-file "/var/run/nginx.pid"
                               read)))
                    (kill pid SIGHUP))))

(define %certbot-configuration
  (certbot-configuration
   (webroot "/var/www")
   (email "ludovic.courtes@inria.fr")
   (certificates
    (list (certificate-configuration
           (domains '("bayfront.guix.gnu.org"
                      "logs.guix.gnu.org"
                      "bayfront.guix.info"
                      "hpc.guix.info"
                      "guix-hpc.bordeaux.inria.fr"))
           (deploy-hook %nginx-deploy-hook))))))

(define %custom-cuirass
  (package
    (inherit cuirass)
    (version "dev")
    (source (git-checkout
             (commit "cb2c4e3d8f7eda187adf6da1fc35aef838c49828")
             (url "https://git.savannah.gnu.org/git/guix/guix-cuirass.git")))))

(define guix-hpc-web-site
  (static-web-site-configuration
   (git-url "https://gitlab.inria.fr/guix-hpc/website.git")
   (directory "/srv/guix-hpc-web")))

(define %motd
  (plain-file "motd"
              "\
   ░░░                                     ░░░
    ░░▒▒░░░░░░░░░               ░░░░░░░░░▒▒░░
     ░░▒▒▒▒▒░░░░░░░           ░░░░░░░▒▒▒▒▒░
         ░▒▒▒░░▒▒▒▒▒         ░░░░░░░▒▒░
               ░▒▒▒▒░       ░░░░░░
                ▒▒▒▒▒      ░░░░░░
                 ▒▒▒▒▒     ░░░░░
                 ░▒▒▒▒▒   ░░░░░    Welcome to bayfront!
                  ▒▒▒▒▒   ░░░░░
                   ▒▒▒▒▒ ░░░░░
                   ░▒▒▒▒▒░░░░░
                    ▒▒▒▒▒▒░░░
                     ▒▒▒▒▒▒░

Best practices:

  1. Store everything in guix-maintenance.git.
  2. Use the Git checkouts of Guix and guix-maintenance in ~root.
  3. Notify guix-sysadmin@gnu.org when reconfiguring.
  4. Notify guix-sysadmin@gnu.org when something goes wrong.

Happy hacking!\n"))

(define gnu-ns1-ip4
  ;; IPv4 address of "ns1.gnu.org".
  "209.51.188.164")

(define %build-node-keys
  ;; Signing keys of the build nodes.
  (list (local-file "keys/guix/harbourfront.guix.info-export.pub")
        (local-file "keys/guix/milano-guix-1.di.unimi.it-export.pub")))

(define %hpcguix-web-channels
  ;; Channels picked up and displayed by hpcguix-web.
  #~(append %default-channels
            (list (channel
                   (name 'guix-hpc)
                   (url "https://gitlab.inria.fr/guix-hpc/guix-hpc.git"))
                  (channel
                   (name 'guix-past)
                   (url "https://gitlab.inria.fr/guix-hpc/guix-past")
                   (introduction
                    (make-channel-introduction
                     "0c119db2ea86a389769f4d2b9c6f5c41c027e336"
                     (openpgp-fingerprint
                      "3CE4 6455 8A84 FDC6 9DB4  0CFB 090B 1199 3D9A EBB5"))))
                  (channel
                   (name 'guix-science)
                   (url "https://github.com/guix-science/guix-science.git")
                   (introduction
                    (make-channel-introduction
                     "b1fe5aaff3ab48e798a4cce02f0212bc91f423dc"
                     (openpgp-fingerprint
                      "CA4F 8CF4 37D7 478F DA05  5FD4 4213 7701 1A37 8446")))))))

(operating-system
  (host-name "bayfront")
  (timezone "Europe/Paris")
  (locale "en_US.UTF-8")

  (bootloader (bootloader-configuration
               (bootloader grub-bootloader)
               (target "/dev/sda")
               (terminal-outputs '(console))))

  (mapped-devices (list (mapped-device
                         (source (list "/dev/sda2" "/dev/sdb2"))
                         (target "/dev/md0")
                         (type raid-device-mapping))))
  (file-systems (cons (file-system
                        (device "/dev/md0")
                        (mount-point "/")
                        (type "ext4")
                        (dependencies mapped-devices))
                      %base-file-systems))

  ;; Add a kernel module for RAID-10.
  (initrd-modules (cons "raid10" %base-initrd-modules))

  (packages (cons* certbot wget iptables jnettop
                   mdadm vim lm-sensors openssh
                   ;; This is needed to set GIT_SSL_CAINFO allowing
                   ;; Cuirass to fetch sources via HTTPS.
                   nss-certs
                   %base-packages))

  (services (cons* ;; TODO: create a bonding interface over ens9 + ens10
                   ;; TODO: configure ens10 as with:
                   ;;   ip a add dev ens10 2a01:474:0::56/48
                   ;;   ip -6 route add default via 2a01:474:0::126
                   (static-networking-service
                    "ens10" "185.233.100.56"
                    #:netmask "255.255.255.128"
                    #:gateway "185.233.100.126"
                    #:name-servers '("185.233.100.100" "185.233.100.101"))

                   ;; Alternate interface.
                   (static-networking-service
                    "ens9" "185.233.100.57"
                    #:netmask "255.255.255.128"
                    ;; Don't repeat #:gateway and #:name-servers.
                    )

                   ;; Make SSH and HTTP/HTTPS available over Tor.
                   (tor-hidden-service "http"
                                       '((22 "127.0.0.1:22")
                                         (80 "127.0.0.1:80")
                                         (443 "127.0.0.1:443")))
                   (service tor-service-type)

                   (service prometheus-node-exporter-service-type)

                   (service ntp-service-type)

                   ;; DNS
                   (service knot-service-type
                            (knot-configuration
                              (zones (list (knot-zone-configuration
                                             (inherit guix.gnu.org-zone)
                                             (zonefile-load 'difference-no-serial)
                                             ;; (dnssec-policy "default")
                                             (acl '("transfer-allow"
                                                    "gnu-transfer"))
                                             (notify '("gnu-master")))))
                              (acls (list (knot-acl-configuration
                                            (id "transfer-allow")
                                            (address (list berlin-ip4))
                                            (action '(transfer)))
                                          (knot-acl-configuration
                                            (id "gnu-transfer")
                                            (address (list gnu-ns1-ip4))
                                            (action '(transfer)))))

                              (remotes (list (knot-remote-configuration
                                              (id "gnu-master")
                                              (address (list gnu-ns1-ip4)))))))

                   ;; Runnning hpc.guix.info.
                   (service static-web-site-service-type
                            guix-hpc-web-site)

                   ;; hpcguix-web as it can be seen at
                   ;; <https://hpc.guix.info/browse>.
                   (service hpcguix-web-service-type
                            (hpcguix-web-configuration
                             (specs
                              #~(begin
                                  (use-modules (guix channels))

                                  (define site-config
                                   (hpcweb-configuration
                                    (title-prefix "Guix-HPC — ")
                                    (package-filter-proc (const #t))
                                    (package-page-extension-proc
                                     (lambda (path)
                                       (let ((url (string-append
                                                   "http://data.guix.gnu.org/repository/1/branch/master/package/"
                                                   (basename path))))
                                         `(div
                                           (a (@ (href ,url))
                                              "View package version history.")))))
                                    (menu '(("/about"  "ABOUT")
                                            ("/browse" "BROWSE")
                                            ("/blog"   "BLOG")))
                                    (channels #$%hpcguix-web-channels)))))))

                   (service certbot-service-type %certbot-configuration)
                   (service goggles-service-type)

                   (modify-services
                       (frontend-services %sysadmins
                                          #:authorized-keys %build-node-keys
                                          #:nar-ttl (* 7 24 3600)
                                          #:motd %motd
                                          #:max-jobs 4
                                          #:cores 6
                                          #:build-accounts-to-max-jobs-ratio 16
                                          #:branches '("master")
                                          #:systems '("x86_64-linux")
                                          #:nginx-config-file
                                          (file-append %nginx-config
                                                       "/bayfront.conf"))
                     (openssh-service-type
                      config => (openssh-configuration
                                 (inherit config)
                                 (password-authentication? #f)))
                     (cuirass-service-type
                      config => (cuirass-configuration
                                 (inherit config)
                                 (cuirass %custom-cuirass)))))))
