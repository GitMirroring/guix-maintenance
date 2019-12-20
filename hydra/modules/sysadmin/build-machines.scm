;;; GNU Guix system administration tools.
;;;
;;; Copyright © 2016, 2017, 2019 Ludovic Courtès <ludo@gnu.org>
;;; Copyright © 2017, 2018, 2019 Ricardo Wurmus <rekado@elephly.net>
;;;
;;; This program is free software: you can redistribute it and/or modify
;;; it under the terms of the GNU General Public License as published by
;;; the Free Software Foundation, either version 3 of the License, or
;;; (at your option) any later version.
;;;
;;; This program is distributed in the hope that it will be useful,
;;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;;; GNU General Public License for more details.
;;;
;;; You should have received a copy of the GNU General Public License
;;; along with this program.  If not, see <http://www.gnu.org/licenses/>.

(define-module (sysadmin build-machines)
  #:use-module (gnu)
  #:use-module (gnu bootloader)
  #:use-module (gnu bootloader grub)
  #:use-module (gnu services base)
  #:use-module (gnu services ssh)
  #:use-module (gnu services mcron)
  #:use-module (gnu services monitoring)
  #:use-module (gnu services networking)
  #:use-module (gnu services virtualization)
  #:use-module (guix gexp)
  #:use-module (sysadmin people)
  #:use-module (gnu packages ssh)
  #:export (build-machine-os
            berlin-build-machine-os
            berlin-new-build-machine-os))

;;; Commentary:
;;;
;;; Configuration of build machines.
;;;
;;; Code:

(define* (build-machine-os host-name sysadmins
                           #:key (authorized-guix-keys '()))
  "Return the <operating-system> declaration for a build machine called
HOST-NAME and accessibly by SYSADMINS, with the given AUTHORIZED-GUIX-KEYS."
  (define gc-job
    ;; Run 'guix gc' at 3AM every day.
    #~(job '(next-hour '(3))
           "guix gc -F 40G"))

  (operating-system
    (host-name host-name)
    (timezone "Europe/Paris")
    (locale "en_US.UTF-8")

    (bootloader (bootloader-configuration
                 (bootloader grub-bootloader)
                 (target "/dev/sda")))
    (file-systems (cons (file-system
                          (device (file-system-label "my-root"))
                          (mount-point "/")
                          (type "ext4"))
                        %base-file-systems))

    (services (cons* (service sysadmin-service-type sysadmins)
                     (service openssh-service-type)
                     (service dhcp-client-service-type)
                     (service mcron-service-type (list gc-job))
                     (modify-services %base-services
                       (guix-service-type config =>
                                          (guix-configuration
                                           (inherit config)
                                           (use-substitutes? #f)
                                           (authorized-keys
                                            authorized-guix-keys))))))))

(define* (berlin-build-machine-os id
                                  #:key
                                  (authorized-guix-keys '())
                                  (emulated-architectures '()))
  "Return the <operating-system> declaration for a build machine for
berlin.guixsd.org with integer ID, with the given
AUTHORIZED-GUIX-KEYS.  Add a 'qemu-binfmt-service' for
EMULATED-ARCHITECTURES, unless it's empty."

  (define gc-job
    ;; Run 'guix gc' at 3AM and 3PM every day.
    #~(job '(next-hour '(3 15))
           "guix gc -F 90G"))

  (define sysadmins
    (list (sysadmin (name "ludo")
                    (full-name "Ludovic Courtès")
                    (ssh-public-key (local-file "../../keys/ssh/ludo.pub")))
          (sysadmin (name "rekado")
                    (full-name "Ricardo Wurmus")
                    (ssh-public-key (local-file "../../keys/ssh/rekado.pub")))
          (sysadmin (name "hydra")                ;fake sysadmin
                    (full-name "Hydra User")
                    (restricted? #t)
                    (ssh-public-key
                     (local-file "../../keys/ssh/hydra.gnu.org.pub")))))


  (operating-system
    (host-name (format #f "hydra-guix-~2,'0d" id))
    (timezone "Europe/Berlin")
    (locale "en_US.utf8")
    (kernel-arguments '("console=tty0" "console=ttyS1,9600n8"))
    (initrd-modules (append (list "sata_nv") %base-initrd-modules))
    (bootloader (bootloader-configuration
                 (bootloader grub-bootloader)
                 (target "/dev/sda")
                 (terminal-inputs '(serial))
                 (terminal-outputs '(serial))))
    (file-systems (cons (file-system
                          (device (file-system-label "my-root"))
                          (mount-point "/")
                          (type "ext4"))
                        %base-file-systems))
    (users (cons (user-account
                  (name "bi-admin")
                  (comment "Local admin")
                  (group "users")
                  (supplementary-groups '("wheel"))
                  (home-directory "/home/bi-admin"))
                 %base-user-accounts))

    (packages (cons* openssh %base-packages))
    (services (cons* (simple-service 'guile-load-path-in-global-env
                                     session-environment-service-type
                                     `(("GUILE_LOAD_PATH"
                                        . "/run/current-system/profile/share/guile/site/2.2")
                                       ("GUILE_LOAD_COMPILED_PATH"
                                        . ,(string-append "/run/current-system/profile/lib/guile/2.2/site-ccache:"
                                                          "/run/current-system/profile/share/guile/site/2.2"))))
                     (agetty-service (agetty-configuration
                                      (tty "ttyS1")
                                      (baud-rate "9600")))
                     (static-networking-service "enp0s8"
                                                (format #f "141.80.167.~d" (+ 131 id))
                                                #:netmask "255.255.255.192"
                                                #:gateway "141.80.167.129")
                     (service zabbix-agent-service-type
                              (zabbix-agent-configuration
                               (server '("141.80.167.131"))
                               (server-active '("141.80.167.131"))))
                     (service mcron-service-type
                              (mcron-configuration
                               (jobs (list gc-job))))
                     (service ntp-service-type
                              (ntp-configuration
                               (allow-large-adjustment? #t)))
                     (service sysadmin-service-type sysadmins)
                     (service openssh-service-type
                              (openssh-configuration
                               (extra-content "\
Match Address 141.80.167.131
  PermitRootLogin yes")))

                     `(,@(if (null? emulated-architectures)
                             '()
                             (list (service qemu-binfmt-service-type
                                            (qemu-binfmt-configuration
                                             (platforms
                                              (apply lookup-qemu-platforms
                                                     emulated-architectures))
                                             (guix-support? #t)))))

                       ,@(modify-services %base-services
                           (guix-service-type config =>
                                              (guix-configuration
                                               (inherit config)
                                               (use-substitutes? #f)
                                               (authorized-keys
                                                authorized-guix-keys)))))))))

(define* (berlin-new-build-machine-os id
                                      #:key
                                      (authorized-guix-keys '())
                                      (emulated-architectures '()))
  "Return the <operating-system> declaration for a build machine for
berlin.guixsd.org with integer ID, with the given
AUTHORIZED-GUIX-KEYS.  Add a 'qemu-binfmt-service' for
EMULATED-ARCHITECTURES, unless it's empty."

  (define gc-job
    ;; Run 'guix gc' at 3AM and 3PM every day.
    #~(job '(next-hour '(3 15))
           "guix gc -F 90G"))

  (define sysadmins
    (list (sysadmin (name "ludo")
                    (full-name "Ludovic Courtès")
                    (ssh-public-key (local-file "../../keys/ssh/ludo.pub")))
          (sysadmin (name "rekado")
                    (full-name "Ricardo Wurmus")
                    (ssh-public-key (local-file "../../keys/ssh/rekado.pub")))
          (sysadmin (name "hydra")      ;fake sysadmin
                    (full-name "Hydra User")
                    (restricted? #t)
                    (ssh-public-key
                     (local-file "../../keys/ssh/hydra.gnu.org.pub")))))
  (operating-system
    (host-name (format #f "hydra-guix-~3,'0d" id))
    (timezone "Europe/Berlin")
    (locale "en_US.utf8")
    (kernel-arguments '("console=tty0" "console=ttyS1,9600n8"))
    (keyboard-layout
     (keyboard-layout "us" "altgr-intl"))
    (bootloader
     (bootloader-configuration
      (bootloader grub-efi-bootloader)
      (target "/boot/efi")
      (keyboard-layout keyboard-layout)
      (terminal-inputs '(serial))
      (terminal-outputs '(serial))))
    (initrd-modules (append (list "megaraid_sas")
                            %base-initrd-modules))
    (hosts-file
     (plain-file "hosts"
                 (string-append "127.0.0.1 localhost " host-name "\n"
                                "::1       localhost " host-name "\n"
                                "141.80.167.131 ci.guix.gnu.org\n")))
    (swap-devices (list "/dev/sda2"))
    (file-systems
     (cons* (file-system
              (mount-point "/boot/efi")
              (device "/dev/sda1")
              (type "vfat"))
            (file-system
              (mount-point "/")
              (device (file-system-label "my-root"))
              (type "ext4"))
            %base-file-systems))
    (packages (cons* openssh %base-packages))
    (services
     (cons* (simple-service 'guile-load-path-in-global-env
                            session-environment-service-type
                            `(("GUILE_LOAD_PATH"
                               . "/run/current-system/profile/share/guile/site/2.2")
                              ("GUILE_LOAD_COMPILED_PATH"
                               . ,(string-append "/run/current-system/profile/lib/guile/2.2/site-ccache:"
                                                 "/run/current-system/profile/share/guile/site/2.2"))))
            (agetty-service (agetty-configuration
                             (tty "ttyS1")
                             (baud-rate "9600")))
            (service dhcp-client-service-type)
            (service zabbix-agent-service-type
                     (zabbix-agent-configuration
                      (server '("141.80.167.131"))
                      (server-active '("141.80.167.131"))))
            (service mcron-service-type
                     (mcron-configuration
                      (jobs (list gc-job))))
            (service ntp-service-type
                     (ntp-configuration
                      (allow-large-adjustment? #t)))
            (service sysadmin-service-type sysadmins)
            (service openssh-service-type
                     (openssh-configuration
                      (extra-content "\
Match Address 141.80.167.131
  PermitRootLogin yes")))

            `(,@(if (null? emulated-architectures)
                    '()
                    (list (service qemu-binfmt-service-type
                                   (qemu-binfmt-configuration
                                    (platforms
                                     (apply lookup-qemu-platforms
                                            emulated-architectures))
                                    (guix-support? #t)))))

              ,@(modify-services %base-services
                  (guix-service-type config =>
                                     (guix-configuration
                                      (inherit config)
                                      (use-substitutes? #f)
                                      (authorized-keys
                                       authorized-guix-keys)))))))))

;;; build-machines.scm end here
