(use-modules (gnu))
(use-service-modules mcron networking ssh)
(use-package-modules certs screen ssh vim)

(define gc-jobs
  (list #~(job '(next-hour  '(3)) "guix gc -F 200G")
        #~(job '(next-hour '(15)) "guix gc -F 100G")))

(operating-system
  (host-name "harbourfront")
  (timezone "Europe/Paris")
  (locale "en_US.utf8")

  (bootloader (bootloader-configuration
               (bootloader grub-bootloader)
               (targets '("/dev/sda"))
               (terminal-outputs '(console))))

  (file-systems (cons (file-system
                        (device (file-system-label "my-root"))
                        (mount-point "/")
                        (type "ext4"))
                      %base-file-systems))

  ;; Add kernel module for Symbios Logic SAS1068E
  (initrd-modules (append (list "mptsas")
                          %base-initrd-modules))

  (users (cons* (user-account
                 (name "andreas")
                 (comment "Andreas Enge")
                 (group "users")
                 (supplementary-groups '("wheel"))
                 (home-directory "/home/andreas"))
                (user-account
                 (name "cbaines")
                 (comment "Christopher Baines")
                 (group "users")
                 (supplementary-groups '("wheel"))
                 (home-directory "/home/cbaines"))
                (user-account
                 (name "bayfront")
                 (comment "Bayfront Offload")
                 (group "users")
                 (home-directory "/home/bayfront"))
                %base-user-accounts))

  ;; Globally-installed packages.
  (packages (cons* nss-certs screen openssh vim %base-packages))

  (services (cons* (service static-networking-service-type
                     (list
                       (static-networking
                         (addresses
                           (list
                             (network-address
                               (device "enp12s0f0")
                               (value "147.210.17.78/23"))))
                         (routes
                           (list
                             (network-route
                               (destination "default")
                               (gateway "147.210.17.254"))))
                         (name-servers
                           '("147.210.16.143" "147.210.16.214")))))
                   (service openssh-service-type
                     (openssh-configuration
                       (permit-root-login 'prohibit-password)
                       (authorized-keys
                         `(("andreas" ,(local-file "keys/ssh/andreas.pub"))
                           ("cbaines" ,(local-file "keys/ssh/cbaines.pub"))
                           ("bayfront" ,(local-file "keys/ssh/bayfront.pub"))
                           ("root" ,(local-file "keys/ssh/andreas.pub"))))))
                   (service mcron-service-type
                            (mcron-configuration
                             (jobs gc-jobs)))
                   (service ntp-service-type)
                   (modify-services %base-services
                     (guix-service-type config =>
                                        (guix-configuration
                                         (use-substitutes? #f)))))))

