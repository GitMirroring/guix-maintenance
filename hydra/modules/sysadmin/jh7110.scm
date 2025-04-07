;;; jh7110 build machines.
;;;
;;; Copyright © 2025 Zheng Junjie <z572@z572.online>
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

(define-module (sysadmin jh7110)
  #:use-module (gnu)
  #:use-module (gnu bootloader u-boot)
  #:use-module (gnu packages screen)
  #:use-module (gnu packages ssh)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages certs)
  #:use-module (gnu services avahi)
  #:use-module (gnu services cuirass)
  #:use-module (gnu services linux)
  #:use-module (gnu services networking)
  #:use-module (gnu services mcron)
  #:use-module (gnu services ssh)
  #:use-module (gnu services vpn)
  #:use-module (srfi srfi-1)
  #:use-module (srfi srfi-26)
  #:use-module ((sysadmin services) #:select (berlin-wireguard-peer))
  #:export (jh7110-system))

(define (sysadmin name full-name)
  (user-account
   (name name)
   (comment full-name)
   (group "users")
   (supplementary-groups '("wheel"))
   (home-directory (string-append "/home/" name))))

(define %accounts
  (list (sysadmin "ludo" "Ludovic Courtès")
        (sysadmin "rekado" "Ricardo Wurmus")
        (sysadmin "mathieu" "Mathieu Othacehe")
        (sysadmin "maxim" "Maxim Cournoyer")
        (sysadmin "cbaines" "Christopher Baines")
        (sysadmin "roptat" "Julien Lepiller")
        (sysadmin "janneke" "Janneke Nieuwenhuizen")
        (user-account
         (name "hydra")
         (comment "Hydra User")
         (group "users")
         (home-directory (string-append "/home/" name)))))

(define %authorized-guix-keys
  ;; List of authorized 'guix archive' keys.
  (list (local-file "../../keys/guix/berlin.guixsd.org-export.pub")

        ;; Exceptionally, allow exports from Ludo's laptop.  This is
        ;; necessary for the release process.
        (local-file "../../keys/guix/ludo-laptop-export.pub")
        ;; Likewise for Maxim's desktop.
        (local-file "../../keys/guix/maxim-desktop-export.pub")))

(define gc-job
  ;; Run 'guix gc' at 3AM every day.
  #~(job '(next-hour '(3)) "guix gc -F 50G"))

(define* (jh7110-system name #:key wireguard-ip)
  (operating-system
    (host-name name)
    (timezone "Etc/UTC")
    (locale "en_US.utf8")

    (bootloader (bootloader-configuration
                 (bootloader u-boot-starfive-visionfive2-bootloader)
                 (targets '("/dev/mmcblk0"))))
    (initrd-modules (cons* "mmc_block"
                           "clk-starfive-jh7110-aon"
                           "clk-starfive-jh7110-stg"
                           "phy-jh7110-dphy-tx"
                           "pcie_starfive"
                           "nvme"
                           %base-initrd-modules))
    (firmware '())
    (file-systems (cons* (file-system
                           (device (file-system-label "Guix_image"))
                           (mount-point "/")
                           (type "ext4"))
                         %base-file-systems))

    (users (append %accounts %base-user-accounts))
    (services
     (cons*
      (service openssh-service-type
               (openssh-configuration
                (openssh openssh-sans-x)
                (password-authentication? #f)
                (authorized-keys
                 `(("ludo" ,(local-file "../../keys/ssh/ludo.pub"))
                   ("rekado" ,(local-file "../../keys/ssh/rekado.pub"))
                   ("dannym" ,(local-file "../../keys/ssh/dannym.pub"))
                   ("janneke" ,(local-file "../../keys/ssh/janneke.pub"))
                   ("mathieu" ,(local-file "../../keys/ssh/mathieu.pub"))
                   ("maxim" ,(local-file "../../keys/ssh/maxim.pub"))
                   ("andreas" ,(local-file "../../keys/ssh/andreas.pub"))))))

      (service dhcp-client-service-type)
      (service mcron-service-type
               (mcron-configuration
                (jobs (list gc-job))))
      (service avahi-service-type)
      (service cuirass-remote-worker-service-type
               (cuirass-remote-worker-configuration
                (workers 2)
                (server "10.0.0.1:5555") ;berlin
                (systems '("riscv64-linux"))
                (substitute-urls '("http://10.0.0.1"))))
      (service wireguard-service-type
               (wireguard-configuration
                (addresses (list wireguard-ip))
                (peers
                 (list berlin-wireguard-peer))))
      (service zram-device-service-type (zram-device-configuration
                                         (size "4G")
                                         (compression-algorithm 'ZSTD)
                                         (priority 100)))

      (service ntp-service-type)
      (service agetty-service-type
               (agetty-configuration
                (extra-options '("-L"))
                (baud-rate "115200")
                (term "vt100")
                (tty "ttyS0")))

      (modify-services %base-services
        (guix-service-type config =>
                           (guix-configuration
                            (inherit config)
                            (max-silent-time 7200)
                            (substitute-urls
                             '("https://ci.guix.gnu.org"))
                            (authorized-keys
                             %authorized-guix-keys)
                            (extra-options
                             '("--max-jobs=2" "--cores=3")))))))

    (packages (cons* screen openssh-sans-x strace
                     %base-packages))

    ;; Allow sysadmins (sudoers) to use 'sudo' without a password so
    ;; they can 'guix deploy' these machines as their own user.
    (sudoers-file
     (plain-file "sudoers"
                 (string-join
                  (append (remove (cut string-prefix? "%wheel" <>)
                                  (string-split
                                   (string-trim-right (plain-file-content
                                                       %sudoers-specification))
                                   #\newline))
                          (list "%wheel ALL = NOPASSWD: ALL\n")) "\n")))))
