;; OS configuration for bayfront, the frontend of the compile farm.

(use-modules (gnu) (guix) (sysadmin people) (sysadmin services) (sysadmin dns))
(use-service-modules base dns networking admin shepherd)
(use-package-modules admin certs linux ssh tls vim package-management web wget)

(define %sysadmins
  ;; The sysadmins.
  (list (sysadmin (name "ludo")
                  (full-name "Ludovic Courtès")
                  (ssh-public-key (local-file "keys/ssh/ludo.pub")))
        (sysadmin (name "andreas")
                  (full-name "Andreas Enge")
                  (ssh-public-key (local-file "keys/ssh/andreas.pub")))
        (sysadmin (name "dannym")
                  (full-name "Danny Milosavljevic")
                  (ssh-public-key (local-file "keys/ssh/dannym.pub")))
        (sysadmin (name "efraim")
                  (full-name "Efraim Flashner")
                  (ssh-public-key (local-file "keys/ssh/efraim.pub")))
        (sysadmin (name "rekado")
                  (full-name "Ricardo Wurmus")
                  (ssh-public-key (local-file "keys/ssh/rekado.pub")))
        (sysadmin (name "roptat")
                  (full-name "Julien Lepiller")
                  (ssh-public-key (local-file "keys/ssh/roptat.pub")))))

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
                       (substitute* "bayfront-locations.conf"
                         (("@WWWROOT@")
                          #$(local-file "nginx/html" #:recursive? #t)))))))
(define %motd
  ;; Message of the day!  Libcaca's img2txt gives something that's not so
  ;; great.
  (plain-file "motd"
              "\
 :                               .
 S:                            S
  : 8  . . :8         t . . .  ;
     %888.   ;       :   SX8@
          t 8       %  .
           .8 8     .
           .88     t  :     Welcome to bayfront!
            .  t   .8
             .  % .  8
             8   8 8
              .  X  8
              8 8@8

Best practices:

  1. Store everything in guix-maintenance.git.
  2. Use the Git checkouts of Guix and guix-maintenance in ~root.
  3. Notify guix-sysadmin@gnu.org when reconfiguring.
  4. Notify guix-sysadmin@gnu.org when something goes wrong.

Happy hacking!\n"))

(define gnu-ns1-ip4
  ;; IPv4 address of "ns1.gnu.org".
  "209.51.188.164")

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

                   (service ntp-service-type)

                   ;; DNS
                   (service knot-service-type
                            (knot-configuration
                              (zones (list (knot-zone-configuration
                                             (inherit guix.gnu.org-zone)
                                             (zonefile-load 'difference)
                                             (dnssec-policy "default")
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

                              ;; The 'secrets.conf' file is stored
                              ;; out-of-band.  It contains the definition of
                              ;; the "gnu-update-key" key.
                              (includes '("/etc/knot/secrets.conf"))

                              (remotes (list (knot-remote-configuration
                                              (id "gnu-master")
                                              (address (list gnu-ns1-ip4))
                                              (key "gnu-update-key"))))))

                   (frontend-services %sysadmins
                                      #:nar-ttl (* 45 24 3600)
                                      #:motd %motd
                                      #:max-jobs 10
                                      #:cores 6
                                      #:systems '("x86_64-linux" "armhf-linux")
                                      #:nginx-config-file
                                      (file-append %nginx-config
                                                   "/bayfront.conf")))))
