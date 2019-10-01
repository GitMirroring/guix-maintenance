;; Guix System configuration for milano-guix-1.unimi.it build machine
;; HP ProLiantDL380p Gen8
;; Copyright © 2019 Giovanni Biscuolo <g@xelera.eu>
;; Released under the GNU GPLv3 or any later version.

(use-modules (gnu))
(use-service-modules networking mcron ssh virtualization)
(use-package-modules screen ssh linux)

;; The following definition are **almost** copied from dover.scm: a
;; quick hack to have a(n almost) self contained config file

;; FIXME: refactor using modules (e.g. like berlin.scm)

(define (sysadmin name full-name)
  (user-account
   (name name)
   (comment full-name)
   (group "users")
   (supplementary-groups '("wheel" "kvm"))
   (home-directory (string-append "/home/" name))))

(define %accounts
  (list (sysadmin "ludo" "Ludovic Courtès")
        (sysadmin "rekado" "Ricardo Wurmus")
        (sysadmin "andreas" "Andreas Enge")
        (sysadmin "cbaines" "Christopher Baines")
        (sysadmin "degrees380" "Giovanni Biscuolo")
        (sysadmin "atrent" "Andrea Trentini")
        (user-account
         (name "hydra")
         (comment "Hydra User")
         (group "users")
         (home-directory (string-append "/home/" name)))
        (user-account
         (name "bayfront")
         (comment "Bayfront Offload")
         (group "users")
         (home-directory (string-append "/home/" name)))))

(define %authorized-guix-keys
  ;; List of authorized 'guix archive' keys.
  (list (local-file "keys/guix/berlin.guixsd.org-export.pub")
        (local-file "keys/guix/bayfront.guix.info-export.pub")))

(define gc-job
  ;; Run 'guix gc' at 3AM every day.
  #~(job '(next-hour '(3)) "guix gc -F 50G"))

(define btrfs-job
  ;; Run 'btrfs balance' every three days to make free space.
  #~(job (lambda (now)
           (next-day-from now (range 1 31 3)))
         (string-append #$btrfs-progs "/bin/btrfs balance "
                        "start -dusage=50 -musage=70 /")))

;; The actual machine

(operating-system
  (locale "en_US.utf8")
  (timezone "Europe/Rome")
  (keyboard-layout
   (keyboard-layout "it" "winkeys"))

  (kernel-arguments '("vga=791"))

  (initrd-modules (append (list "hpsa")
                          %base-initrd-modules))

  (bootloader
   (bootloader-configuration
    (bootloader grub-bootloader)
    (target "/dev/sda")
    (keyboard-layout keyboard-layout)))

  (file-systems
   (cons* (file-system
            (mount-point "/")
            (device
             (uuid "620115c7-89c7-4d79-a0bb-4957057d9991"))
            (type "btrfs"))
          %base-file-systems))

  (swap-devices '("/dev/sda2"))

  (host-name "milano-guix-1")

  (users (append %accounts %base-user-accounts))

  (packages (cons* btrfs-progs screen openssh strace %base-packages))

  ;; Services
  (services
   (append (list
            (service dhcp-client-service-type)

            (service openssh-service-type
                     (openssh-configuration
                      (port-number 22)
		      (extra-content "ListenAddress 0.0.0.0")
                      (authorized-keys
                       `(("degrees380" ,(local-file "keys/ssh/degrees380.pub"))
                         ("bayfront" ,(local-file "keys/ssh/bayfront.pub"))
                         ("atrent" ,(local-file "keys/ssh/atrent.pub"))
                         ("ludo" ,(local-file "keys/ssh/ludo.pub"))
                         ("andreas" ,(local-file "keys/ssh/andreas.pub"))
                         ("cbaines" ,(local-file "keys/ssh/cbaines.pub"))
                         ("rekado" ,(local-file "keys/ssh/rekado.pub"))))))

            (service ntp-service-type)

            (service qemu-binfmt-service-type
                     (qemu-binfmt-configuration
                      (platforms (lookup-qemu-platforms "arm" "aarch64"))
                      (guix-support? #t)))

            (service mcron-service-type
                     (mcron-configuration
                      (jobs (list gc-job btrfs-job)))))

           (modify-services %base-services
             (guix-service-type config =>
                                (guix-configuration
                                 (inherit config)
                                 (use-substitutes? #f)
                                 (authorized-keys
                                  %authorized-guix-keys)))))))
