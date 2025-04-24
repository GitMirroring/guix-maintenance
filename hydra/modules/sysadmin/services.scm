;;; GNU Guix system administration tools.
;;;
;;; Copyright © 2016-2025 Ludovic Courtès <ludo@gnu.org>
;;; Copyright © 2017, 2018, 2020, 2022, 2024 Ricardo Wurmus <rekado@elephly.net>
;;; Copyright © 2022 Leo Famulari <leo@famulari.name>
;;; Copyright © 2023 Maxim Cournoyer <maxim.cournoyer@gmail.com>
;;; Copyright © 2023 Andreas Enge <andreas@enge.fr>
;;; Copyright © 2023 Lars-Dominik Braun <ldb@leibniz-psychology.org>
;;; Copyright © 2024 Arun Isaac <arunisaac@systemreboot.net>
;;; Copyright © 2024 Carlo Zancanaro <carlo@zancanaro.id.au>
;;; Copyright © 2024 Zheng Junjie <873216071@qq.com>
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

(define-module (sysadmin services)
  #:use-module (guix gexp)
  #:use-module (guix git-download)
  #:use-module (guix modules)
  #:use-module (guix records)
  #:use-module ((guix self) #:select (make-config.scm))
  #:use-module ((guix store) #:select (%store-prefix))
  #:use-module (guix least-authority)
  #:use-module (gnu services)
  #:use-module (gnu services admin)
  #:use-module (gnu services base)
  #:use-module (gnu services cuirass)
  #:use-module (gnu services mcron)
  #:use-module (gnu services shepherd)
  #:use-module (gnu services ssh)
  #:use-module (gnu services vpn)
  #:use-module (gnu services web)
  #:use-module ((gnu system file-systems) #:select (file-system-mapping))
  #:use-module ((gnu build linux-container) #:select (%namespaces))
  #:use-module (gnu system shadow)
  #:use-module (guix packages)
  #:use-module (gnu packages)
  #:use-module (gnu packages admin)
  #:use-module (gnu packages base)
  #:use-module (gnu packages ci)
  #:use-module (gnu packages gnupg)
  #:use-module (gnu packages guile)
  #:use-module (gnu packages guile-xyz)
  #:use-module (gnu packages linux)
  #:use-module (gnu packages package-management)
  #:use-module (gnu packages ssh)
  #:use-module (gnu packages tls)
  #:use-module (gnu packages version-control)
  #:use-module (gnu packages web)
  #:use-module ((sysadmin build-machines)
                #:select (berlin-offloading-service-type))
  #:use-module (sysadmin people)
  #:use-module (sysadmin packages)
  #:use-module (srfi srfi-1)
  #:use-module (ice-9 match)
  #:export (firewall-service
            berlin-wireguard-peer
            disk-space-watchdog-service-type
            cuirass-service
            frontend-services
            KiB MiB GiB TiB
            disarchive-configuration
            disarchive-service-type
            goggles-service-type
            goggles-bot-service-type
            goggles-bot-configuration
            crash-dump-service-type

            qa-frontpage-configuration
            qa-frontpage-configuration?
            qa-frontpage-configuration-package
            qa-frontpage-configuration-port
            qa-frontpage-configuration-host
            qa-frontpage-configuration-database
            qa-frontpage-configuration-submit-builds?
            qa-frontpage-configuration-manage-patch-branches?

            qa-frontpage-service-type

            guix-packages-website-configuration
            guix-packages-website-configuration?
            guix-packages-website-configuration-origin
            guix-packages-website-configuration-port
            guix-packages-website-configuration-host

            guix-packages-website-service-type

            guix-mirror-service-type))

(define not-config?
  ;; Select (guix …) and (gnu …) modules, except (guix config).
  (match-lambda
    (('guix 'config) #f)
    (('guix _ ...) #t)
    (('gnu _ ...) #t)
    (_ #f)))

(define cleanup-cuirass-roots
  ;; This program removes Cuirass GC roots that correspond to disk
  ;; images--which typically take 2+GiB and are produced at a high rate--so
  ;; that there's more garbage to collect.
  (program-file
   "cleanup-cuirass-roots"
   (with-extensions (list guile-gcrypt)
     (with-imported-modules `(,@(source-module-closure
                                 '((guix store)
                                   (guix derivations))
                                 #:select? not-config?)
                              ((guix config) => ,(make-config.scm)))
       #~(begin
           (use-modules (ice-9 ftw)
                        (srfi srfi-1))

           (define %roots-directory
             "/var/guix/profiles/per-user/cuirass/cuirass")

           (define now
             (current-time))

           (define (old? stat)
             (< (stat:mtime stat)
                (- now (* 2 3600 24))))

           (define (handle-gc-root file stat deleted)
             ;; Remove disk images, including *-installation (disk images of
             ;; the targets of installation tests); however preserve GC roots
             ;; for *.iso, *.qcow2, *raw-image, which might be build products
             ;; listed at <https://guix.gnu.org/en/download/latest/>.
             (if (and (or (string-suffix? "-test" file)
                          (string-suffix? "-run-vm.sh" file)
                          (string-suffix? "-disk-image" file)
                          (string-suffix? "-iso9660-image" file)
                          (string-suffix? "-iso-image-installer" file)
                          (string-suffix? "-qemu-image" file)
                          (string-suffix? "-image-dir" file)
                          (string-suffix? ".squashfs" file)
                          (string-suffix? "docker-pack.tar.gz" file)
                          (string-suffix? "docker-image.tar.gz" file)
                          (string-suffix? "partition.img" file)
                          (string-suffix? "genimage.cfg" file)
                          (string-suffix? "-os" file)
                          (string-suffix? "-os-encrypted" file)
                          (string-suffix? "-installation" file))
                      (old? stat))
                 (catch 'system-error
                   (lambda ()
                     (delete-file file)
                     (cons file deleted))
                   (lambda args
                     (format (current-error-port)
                             "failed to delete ~a ~a~%" file
                             (system-error-errno args))
                     deleted))
                 deleted))

           ;; Note: 'scandir' would introduce too much overhead due
           ;; to the large number of entries that it would sort.
           (define deleted
             (file-system-fold (const #t)         ;enter?
                               handle-gc-root
                               (lambda (file stat result) result) ;down
                               (lambda (file stat result) result) ;up
                               (lambda (file stat result) result) ;skip
                               (lambda (file stat errno result) result) ;error
                               '()
                               %roots-directory
                               lstat))

           (call-with-output-file "/gnu/big-stuff"
             (lambda (port)
               (for-each (lambda (file)
                           (display file port)
                           (newline port))
                         deleted))))))))

(define (gc-jobs threshold)
  "Return the garbage collection Shepherd timers.  The garbage collection
jobs are run twice a day, when the available free space falls below
THRESHOLD.  THRESHOLD can be set to #f to run a daily full garbage
collection instead."
  (define (make-guix-gc-command threshold)
    #~(#$(file-append guix "/bin/guix") "gc"
       #$@(if threshold
              #~("-F" #$(number->string threshold))
              #~())))

  `(,(shepherd-timer '(cleanup-cuirass-roots)
                     #~(calendar-event #:minutes '(0)
                                       #:hours '(3 15))
                     #~(#$cleanup-cuirass-roots)
                     #:requirement '(user-processes))

    ,(shepherd-service
      (provision '(gc))
      (requirement '(user-processes))
      (modules '((shepherd service timer)))
      (start #~(make-timer-constructor
                (calendar-event #:minutes '(0) #:hours '(4))
                (command '#$(make-guix-gc-command threshold))
                ;; Avoid cluttering /var/log/messages.
                #:log-file "/var/log/gc.log"
                #:wait-for-termination? #t))
      (stop #~(make-timer-destructor))
      (documentation "Periodically collect garbage.")
      (actions (list shepherd-trigger-action)))

    ;; Half a day later, make sure half of our quota is available.
    ,@(if threshold
          (list #~(shepherd-timer '(gc-half)
                                  #~(calendar-event #:minutes '(0)
                                                    #:hours '(16))
                                  (make-guix-gc-command
                                   (quotient threshold 2))
                                  #:requirement '(user-processes)))
          '())))

(define* (guix-daemon-config #:key (max-jobs 5) (cores 4)
                             (build-accounts-to-max-jobs-ratio 4)
                             (authorized-keys '())
                             (substitute-urls '()))
  (guix-configuration
   (substitute-urls substitute-urls)
   (authorized-keys authorized-keys)

   ;; We don't want to let builds get stuck for too long, but we still want
   ;; to allow building, say, Guile 2.2 on armhf-linux, which takes < 3h on
   ;; an OverDrive 1000.
   (max-silent-time 3600)
   (timeout (* 6 3600))

   (log-compression 'gzip)               ;be friendly to 'guix publish' users

   (build-accounts (* build-accounts-to-max-jobs-ratio max-jobs))
   (extra-options (list "--max-jobs" (number->string max-jobs)
                        "--cores" (number->string cores)
                        "--gc-keep-derivations"))))


;;;
;;; Cuirass.
;;;

(define (images-outputs jobs)
  (map (lambda (job)
         `(build-output
           (job ,job)
           (type "image")
           (path "")))
       jobs))

(define (cuirass-specs branches systems)
  "Return the Cuirass specifications to build Guix for the given SYSTEMS."
  #~(list
     #$@(if (member "master" branches)
            #~((specification
                (name "guix")
                (build 'guix)
                (priority 1)
                (systems '("x86_64-linux" "i686-linux"
                           "aarch64-linux" "powerpc64le-linux")))
               (specification
                (name "guix-other-archs")
                (build 'guix)
                (priority 1)
                ;; Restore armhf-linux when it is fixed.
                (systems '("aarch64-linux" "powerpc64le-linux")))
               (specification
                (name "master")
                (build 'all)
                (priority 2)
                ;; TODO: Move "riscv64-linux" to SYSTEMS when it's stable and
                ;; scalable enough.
                (systems (cons "riscv64-linux" '#$systems)))
               (specification
                (name "images")
                (build 'images)
                (build-outputs
                 (list
                  (build-output
                   (job "iso9660-image.*")
                   (type "ISO-9660")
                   (path ""))
                  #$@(images-outputs
                      (list
                       "hurd-barebones\\.qcow2"
                       "pine64-barebones-raw-image"
                       "pinebook-pro-barebones-raw-image"
                       "visionfive2-barebones-raw-image"))))
                (period 86400)
                (priority 3)
                (systems '#$systems))
               (specification
                (name "tarball")
                (build 'tarball)
                (build-outputs
                 (list
                  (build-output
                   (job "binary-tarball.*")
                   (type "archive")
                   (path ""))))
                (period 86400)
                (priority 3)
                (systems '#$systems))
               (specification
                (name "tests")
                (build 'system-tests)
                (period 86400)
                (priority 3)
                (systems '("x86_64-linux")))
               (specification
                (name "source")
                (build '(manifests "etc/manifests/source.scm"))
                (period 7200)
                (priority 3)
                (systems '("x86_64-linux")))
               (specification
                (name "disarchive")
                (build '(manifests "etc/manifests/disarchive.scm"))
                (build-outputs
                 (list (build-output
                        (job "disarchive-collection")
                        (type "archive")
                        (path ""))))
                (period (* 12 3600))
                (priority 2)
                (systems '("x86_64-linux")))
               (specification
                (name "security-updates")
                (build '(manifests "etc/manifests/upgrade.scm"))
                (period (* 12 3600))
                (priority 7)
                (systems '("x86_64-linux" "i686-linux")))
               (specification
                (name "ungrafting")
                (build '(manifests "etc/manifests/ungraft.scm"))
                (period (* 12 3600))
                (priority 6)
                (systems '("x86_64-linux" "i686-linux")))
               (specification
                (name "time-travel")
                (build '(manifests "etc/manifests/time-travel.scm"))
                (period (* 24 3600))
                (priority 3)
                (systems '("x86_64-linux")))
              (specification
                (name "rust-team")
                (build 'all)
                (channels
                 (list (channel
                        (inherit %default-guix-channel)
                        (branch "rust-team"))))
                (priority 4)
                (systems '#$systems)))
            #~())
     #$@(if (member "kernel-updates" branches)
            #~((specification
                (name "kernel-updates")
                (build '(manifests "etc/manifests/kernels.scm"))
                (channels
                 (list (channel
                        (inherit %default-guix-channel)
                        (branch "kernel-updates"))))
                (priority 3)
                (systems '#$systems)))
            #~())

     ;; Bonus specs: projects other than Guix.

     (specification
      (name 'guile)
      (build '(manifests ".guix/manifest.scm"))
      (channels
       (list (channel
              (name 'guile)
              (url "https://git.savannah.gnu.org/git/guile.git")
              (branch "main"))
             %default-guix-channel))
      (priority 5)
      (period 3600)
      (systems '#$systems))

     (specification
      (name 'mumi)
      (build '(channels mumi))
      (channels
       (list (channel
              (name 'mumi)
              (url "https://git.savannah.gnu.org/git/guix/mumi.git")
              (branch "master")
              (introduction
               (make-channel-introduction
                "daee53b8404b4893726f83fb5f8135edea18c88e"
                (openpgp-fingerprint
                 "7F73 0343 F2F0 9F3C 77BF  79D3 2E25 EE8B 6180 2BB3"))))
             %default-guix-channel))
      (priority 5)
      (systems '#$systems))

     (specification
      (name 'shepherd)
      (build '(manifests ".guix/manifest.scm"))
      (channels
       (list (channel
              (name 'shepherd)
              (url "https://git.savannah.gnu.org/git/shepherd.git")
              (branch "main")
              (introduction
               (make-channel-introduction
                "788a6d6f1d5c170db68aa4bbfb77024fdc468ed3"
                (openpgp-fingerprint
                 "3CE4 6455 8A84 FDC6 9DB4  0CFB 090B 1199 3D9A EBB5"))))
             %default-guix-channel))
      (priority 5)
      (period 3600)
      (systems '#$systems))

     (specification
      (name 'skribilo)
      (build '(channels skribilo))
      (channels
       (list (channel
              (name 'skribilo)
              (url "https://git.savannah.gnu.org/git/skribilo.git")
              (branch "main")
              (introduction
               (make-channel-introduction
                "adc9aa9600e27e68b48fa8d1477b9f448f0e3490"
                (openpgp-fingerprint
                 "7F73 0343 F2F0 9F3C 77BF  79D3 2E25 EE8B 6180 2BB3"))))
             %default-guix-channel))
      (priority 5)
      (systems '#$systems))

     (specification
      (name 'cuirass)
      (build '(channels cuirass))
      (channels
       (list (channel
              (name 'cuirass)
              (url "https://git.savannah.gnu.org/git/guix/guix-cuirass.git")
              (branch "main")
              (introduction
               (make-channel-introduction
                "c75620777c33273fcd14261660288ec1b2dc8123"
                (openpgp-fingerprint
                 "3CE4 6455 8A84 FDC6 9DB4  0CFB 090B 1199 3D9A EBB5"))))
             %default-guix-channel))
      (priority 5)
      (systems '#$systems))))


;;;
;;; Firewall.
;;;

(define start-firewall
  ;; Rules to throttle malicious SSH connection attempts.  This will allow at
  ;; most 3 connections per minute from any host, and will block the host for
  ;; another minute if this rate is exceeded.  Taken from
  ;; <http://www.la-samhna.de/library/brutessh.html#3>.
  #~(let ((iptables
           (lambda (str)
             (zero? (apply system*
                           #$(file-append iptables
                                          "/sbin/iptables")
                           (string-tokenize str))))))
      (format #t "Installing iptables SSH rules...~%")
      (and (iptables "-A INPUT -p tcp --dport 22 -m state \
  --state NEW -m recent --set --name SSH -j ACCEPT")
           (iptables "-A INPUT -p tcp --dport 22 -m recent \
  --update --seconds 60 --hitcount 4 --rttl \
  --name SSH -j LOG --log-prefix SSH_brute_force")
           (iptables "-A INPUT -p tcp --dport 22 -m recent \
  --update --seconds 60 --hitcount 4 --rttl --name SSH -j DROP"))))

(define firewall-service
  ;; The "firewall".  Make it a Shepherd service because as an activation
  ;; script it might run too early, before the Netfilter modules can be
  ;; loaded for some reason.
  (simple-service 'firewall shepherd-root-service-type
                  (list (shepherd-service
                         (provision '(firewall))
                         (requirement '())
                         (start #~(lambda ()
                                    #$start-firewall))
                         (respawn? #f)))))


;;;
;;; Wireguard VPN.
;;;

(define berlin-wireguard-peer
  (wireguard-peer
   (name "peer")
   (endpoint "ci.guix.gnu.org:51820")
   (public-key "wOIfhHqQ+JQmskRS2qSvNRgZGh33UxFDi8uuSXOltF0=")
   (allowed-ips '("10.0.0.1/32"))
   (keep-alive 25)))


;;;
;;; Disk space watchdog.
;;;

(define disk-space-check
  ;; Check disk space on the store and on the root file system; stop the
  ;; 'cuirass' service if disk space is too low.
  (match-lambda
    ((low-store low-root)
     (program-file "check-disk-space"
                   (with-imported-modules (source-module-closure
                                           '((gnu services herd)
                                             (guix build syscalls)))
                     #~(begin
                         (use-modules (gnu services herd)
                                      (guix build syscalls))

                         (when (or (< (free-disk-space #$(%store-prefix))
                                      #$low-store)
                                   (< (free-disk-space "/")
                                      #$low-root))
                           (format #t "Low disk space, stopping Cuirass!~%")
                           (stop-service 'cuirass))))))))

(define (disk-space-mcron-jobs thresholds)
  (list #~(job '(next-hour)
               #$(disk-space-check thresholds))))

(define disk-space-watchdog-service-type
  (service-type (name 'disk-space-watchdog)
                (extensions
                 (list (service-extension mcron-service-type
                                          disk-space-mcron-jobs)))
                (description "Stop Cuirass when disk space is too low.")))


;;;
;;; Populating the Disarchive database.
;;;

(define-record-type* <disarchive-configuration>
  disarchive-configuration make-disarchive-configuration
  disarchive-configuration?
  (cuirass-url   disarchive-configuration-cuirass-url
                 (default "https://ci.guix.gnu.org"))
  (directory     disarchive-configuration-directory
                 (default "/var/cache/disarchive")))

(define disarchive-accounts
  ;; Account under which the Disarchive mcron job runs.
  (list (user-account
         (name "disarchive")
         (group "disarchive")
         (home-directory "/var/empty")
         (create-home-directory? #f)
         (shell (file-append shadow "/sbin/nologin"))
         (comment "The Disarchive database user.")
         (system? #t))
        (user-group
         (name "disarchive")
         (system? #t))))

(define (disarchive-activation config)
  "Create the directory where the Disarchive database is to be stored."
  (let ((directory (disarchive-configuration-directory config)))
    (with-imported-modules '((guix build utils))
      #~(begin
          (use-modules (guix build utils))
          (mkdir-p #$directory)
          (let ((pw (getpw "disarchive")))
            (chown #$directory
                   (passwd:uid pw) (passwd:gid pw)))))))

(define (disarchive-mcron-jobs config)
  (define program
    ;; Run 'sync-disarchive-db.scm'; the version of Guix used here doesn't
    ;; matter since only core interfaces are used.
    (program-file "populate-disarchive-database"
                  #~(system* #$(file-append guix "/bin/guix")
                             "repl" "--"
                             #$(local-file "../../sync-disarchive-db.scm")
                             #$(disarchive-configuration-directory config)
                             #$(disarchive-configuration-cuirass-url config))))

  (list #~(job '(next-hour '(23)) #$program
               #:user "disarchive")))

(define disarchive-service-type
  (service-type
   (name 'disarchive)
   (extensions (list (service-extension mcron-service-type
                                        disarchive-mcron-jobs)
                     (service-extension activation-service-type
                                        disarchive-activation)
                     (service-extension account-service-type
                                        (const disarchive-accounts))))
   (description
    "Periodically copy the latest Disarchive metadata obtained from Cuirass
to a selected directory.")
   (default-value (disarchive-configuration))))


;;;
;;; NGINX.
;;;

(define %nginx-config
  ;; Our nginx configuration directory.  It expects 'guix publish' to be
  ;; running on port 3000.
  (computed-file "nginx-config"
                 (with-imported-modules '((guix build utils))
                   #~(begin
                       (use-modules (guix build utils))

                       (mkdir #$output)
                       (chdir #$output)
                       (symlink #$(local-file "nginx/berlin.conf")
                                "berlin.conf")
                       (copy-file #$(local-file
                                     "nginx/bayfront-locations.conf")
                                  "berlin-locations.conf")
                       (substitute* "berlin-locations.conf"
                         (("@WWWROOT@")
                          #$(local-file "nginx/html/berlin" #:recursive? #t)))))))

(define %nginx-cache-activation
  ;; Make sure /var/cache/nginx exists on the first run.
  (simple-service 'nginx-/var/cache/nginx
                  activation-service-type
                  (with-imported-modules '((guix build utils))
                    #~(begin
                        (use-modules (guix build utils))
                        (mkdir-p "/var/cache/nginx")))))

(define %nginx-mime-types
  ;; Provide /etc/nginx/mime.types (and a bunch of other files.)
  (simple-service 'nginx-mime.types
                  etc-service-type
                  `(("nginx" ,(file-append nginx "/share/nginx/conf")))))


(define %certbot-deploy-hook
  ;; Reload nginx after a new certificate is deployed.
  (with-imported-modules '((gnu services herd))
    (program-file "certbot-deploy-hook.scm"
                  #~(begin
                      (use-modules (gnu services herd))
                      (with-shepherd-action 'nginx ('reload) result
                        result)))))

(define %certbot-job
  ;; Attempt to renew the Let's Encrypt certificate twice a week.
  (shepherd-timer '(certbot-renewal)
                  "30 0 * * 2,5"
                  #~(#$(file-append certbot "/bin/certbot")
                     "renew" "--webroot" "--webroot-path" "/var/www"
                     "--deploy-hook" #$%certbot-deploy-hook)
                  #:requirement '(user-processes nginx)))



(define %default-motd
  (plain-file "motd"
              "Welcome to the Guix build frontend!\n\n"))

(define KiB (expt 2 10))
(define MiB (* KiB KiB))
(define GiB (* MiB KiB))
(define TiB (* GiB KiB))

(define* (cuirass-service #:key branches systems nar-ttl)
  (service cuirass-service-type
           (cuirass-configuration
            ;; Choose a high default polling interval (for specifications
            ;; where period = 0) because most branches have a push hook that
            ;; triggers Cuirass:
            ;; <https://savannah.nongnu.org/support/index.php?110939>.
            (interval (* 6 3600))

            ;; Cancel builds that have not been completed one month after
            ;; being queued.  This is unfortunately necessary for
            ;; aarch64-linux, for which build power is lacking.
            (build-expiry (* 30 24 3600))

            (remote-server (cuirass-remote-server-configuration
                            (publish? #f)
                            (trigger-url "http://127.0.0.1")
                            ;; Keep build logs for 9 months.
                            (log-expiry (* 9 30 24 3600))))
            (specifications (cuirass-specs branches systems))
            (parameters "/etc/cuirass.scm"))))

(define (wrapped-guix guix)
  "Wrap GUIX such that the 'GC_RETRY_SIGNALS' environment variable is set to
\"0\".  This is a workaround for <https://issues.guix.gnu.org/74632>."
  (let ((wrapper (program-file "guix"
                               #~(begin
                                   (setenv "GC_RETRY_SIGNALS" "0")
                                   (apply execl #$(file-append guix "/bin/guix")
                                          #$(file-append guix "/bin/guix")
                                          (cdr (command-line)))))))
    (computed-file "guix-no-retry-signals"
                   (with-imported-modules '((guix build utils))
                     #~(begin
                         (use-modules (guix build utils))
                         (mkdir-p (string-append #$output "/bin"))
                         (copy-file #$wrapper
                                    (string-append #$output "/bin/guix")))))))

(define* (frontend-services sysadmins #:key
                            (gc-threshold (* 800 GiB))
                            nginx-config-file
                            (max-jobs 5)
                            (cores 4)
                            (substitute-urls '())
                            (build-accounts-to-max-jobs-ratio 4)
                            (branches '("master" "staging" "core-updates"
                                        "kernel-updates"))
                            (systems '("x86_64-linux" "i686-linux"))
                            (authorized-keys '())
                            (motd %default-motd)
                            (nar-ttl (* 180 24 3600))

                            ;; XXX: Set a threshold larger than the Guix
                            ;; source tree, to please system tests:
                            ;; <https://issues.guix.gnu.org/54447#12>.
                            (cache-bypass-threshold (* 150 MiB))

                            (publish-workers 6))
  "Return the list of services for the build farm frontend."
  (cons* (simple-service 'timers
                         shepherd-root-service-type
                         (cons %certbot-job (gc-jobs gc-threshold)))

         firewall-service

         ;; The Web service.
         (service guix-publish-service-type
                  (guix-publish-configuration

                   ;; XXX: Work around <https://issues.guix.gnu.org/74632>:
                   ;; occasional "Signals delivery fails constantly" from
                   ;; libgc under high load.
                   (guix (wrapped-guix guix))

                   (port 3000)
                   (cache "/var/cache/guix/publish")
                   (ttl nar-ttl)

                   ;; Since 'cuirass remote-worker' instances talk to this
                   ;; 'guix publish', install a negative TTL shorter than the
                   ;; default 10mn.
                   (negative-ttl 120)

                   ;; See
                   ;; <https://lists.gnu.org/archive/html/guix-devel/2021-01/msg00097.html>
                   ;; for the compression ratio/decompression speed
                   ;; tradeoffs.
                   (compression '(("lzip" 9) ("zstd" 19)))
                   (cache-bypass-threshold cache-bypass-threshold)
                   (workers publish-workers)))

         ;; Install /etc/guix/machines.scm with all the build nodes.
         (service berlin-offloading-service-type)

         %nginx-mime-types
         %nginx-cache-activation

         (service crash-dump-service-type)
         (cuirass-service #:branches branches
                          #:systems systems
                          #:nar-ttl nar-ttl)

         (service openssh-service-type
                  (openssh-configuration
                   (password-authentication? #f)))
         (service sysadmin-service-type sysadmins)

         (append (if nginx-config-file
                     (list (service nginx-service-type
                                    (nginx-configuration
                                     (file nginx-config-file))))
                     '())
                 (modify-services %base-services
                   (guix-service-type
                    config => (guix-daemon-config
                               #:substitute-urls substitute-urls
                               #:max-jobs max-jobs
                               #:cores cores
                               #:authorized-keys authorized-keys
                               #:build-accounts-to-max-jobs-ratio
                               build-accounts-to-max-jobs-ratio))
                   (login-service-type
                    config => (login-configuration
                               (inherit config)
                               (motd motd)))))))


;;;
;;; Goggles, for IRC logs at http://logs.guix.gnu.org.
;;;

(define goggles
  ;; The 'goggles' executable.
  (program-file "goggles"
                (with-extensions (list guile-xapian guile-lib)
                  #~(begin
                      (setvbuf (current-output-port) 'line)
                      (setvbuf (current-error-port) 'line)
                      (format (current-error-port) "Starting Goggles...~%")

                      (load-compiled
                       #$(computed-file
                          "goggles.go"
                          #~(begin
                              (use-modules (system base compile))

                              (compile-file
                               #$(local-file "../../goggles.scm")
                               #:output-file #$output))))
                      (main (command-line))))))

(define %goggles-cache-directory
  ;; Directory where Goggles stores its Xapian index.
  "/var/cache/logs.xapian")

(define %goggles-irc-log-directory
  ;; Directory where IRC logs are stored by goggles-bot.  The
  ;; directory is created as part of goggles-bot-activation.
  "/var/www/.well-known/all-logs")

(define %goggles-activation
  (with-imported-modules '((guix build utils))
    #~(begin
        (use-modules (guix build utils))
        (let ((user (getpwnam "goggles")))
          (mkdir-p #$%goggles-cache-directory)
          (chown #$%goggles-cache-directory
                 (passwd:uid user) (passwd:gid user))))))

(define (goggles-shepherd-services goggles)
  (with-imported-modules (source-module-closure
                          '((gnu build shepherd)
                            (gnu system file-systems)))
    (list (shepherd-service
           (provision '(goggles))
           (requirement '(user-processes loopback))
           (documentation "Run Goggles, the web interface for IRC logs.")
           (modules '((gnu build shepherd)
                      (gnu system file-systems)))
           ;; TODO Use the least-authority-wrapper here
           (start #~(make-forkexec-constructor
                     (list #$goggles)
                     #:user "goggles" #:group "goggles"
                     #:log-file "/var/log/goggles.log"

                     ;; Run in a UTF-8 locale for proper rendering of the
                     ;; logs.
                     #:environment-variables
                     (list (string-append "GUIX_LOCPATH=" #$glibc-utf8-locales
                                          "/lib/locale")
                           "LC_ALL=en_US.utf8")))
           (stop #~(make-kill-destructor))))))

(define (goggles-mcron-jobs goggles)
  "Return mcron jobs to update the Xapian indexes by invoking GOGGLES."
  (list #~(job '(next-minute '(0))
               (string-append #$goggles " index")
               #:user "goggles")))

(define %goggles-accounts
  (list (user-account
         (name "goggles")
         (group "goggles")
         (home-directory "/var/empty")
         (create-home-directory? #f)
         (shell (file-append shadow "/sbin/nologin"))
         (comment "The Goggles web interface")
         (system? #t))
        (user-group
         (name "goggles")
         (system? #t))))

(define goggles-service-type
  (service-type
   (name 'goggles)
   (extensions (list (service-extension account-service-type
                                        (const %goggles-accounts))
                     (service-extension activation-service-type
                                        (const %goggles-activation))
                     (service-extension mcron-service-type
                                        goggles-mcron-jobs)
                     (service-extension shepherd-root-service-type
                                        goggles-shepherd-services)))
   (default-value goggles)
   (description "Run Goggles, the IRC log web interface.")))


;;;
;;; Logging IRC channels with goggles-bot.
;;;

(define-record-type* <goggles-bot-configuration>
  goggles-bot-configuration make-goggles-bot-configuration
  goggles-bot-configuration?
  (channels       goggles-bot-configuration-channels
                  (default '("#guix")))
  (log-directory  goggles-bot-configuration-log-directory
                  (default %goggles-irc-log-directory)))

(define goggles-bot-program
  (with-extensions (list guile-irc guile-gnutls)
    (program-file "goggles-bot"
                  #~(load #$(local-file "../../goggles-bot.scm")))))

(define (goggles-bot-shepherd-services config)
  (define channels
    (goggles-bot-configuration-channels config))

  (define log-directory
    (goggles-bot-configuration-log-directory config))

  (define program/wrapped
    (least-authority-wrapper
     goggles-bot-program
     #:name "goggles-bot"
     #:mappings (list (file-system-mapping
                       (source log-directory)
                       (target log-directory)
                       (writable? #t))
                      (file-system-mapping
                       (source (file-append glibc-utf8-locales "/lib/locale"))
                       (target "/run/current-system/locale")))
     #:namespaces (delq 'net %namespaces)
     #:preserved-environment-variables '("GUIX_LOCPATH" "LC_ALL")))

  (list (shepherd-service
         (provision '(goggles-bot))
         (requirement '(user-processes networking))
         (start #~(make-forkexec-constructor
                   (list #$program/wrapped
                         #$(string-append "--directory=" log-directory)
                         #$@(map (lambda (channel)
                                   (string-append "--channel=" channel))
                                 channels))
                   #:user "goggles-bot" #:group "goggles-bot"
                   #:log-file "/var/log/goggles-bot.log"
                   #:environment-variables
                   (list "GUIX_LOCPATH=/run/current-system/locale"
                         "LC_ALL=en_US.utf8")))
         (stop #~(make-kill-destructor))
         (documentation "Run Goggles-Bot, the IRC logging robot."))))

(define %goggles-bot-accounts
  (list (user-account
         (name "goggles-bot")
         (group "goggles-bot")
         (home-directory "/var/empty")
         (create-home-directory? #f)
         (shell (file-append shadow "/sbin/nologin"))
         (comment "The Goggles IRC logging robot.")
         (system? #t))
        (user-group
         (name "goggles-bot")
         (system? #t))))

(define (goggles-bot-activation config)
  (let ((log-directory (goggles-bot-configuration-log-directory config)))
    (with-imported-modules '((guix build utils))
      #~(begin
          (use-modules (guix build utils))
          (let ((user (getpwnam "goggles-bot")))
            (mkdir-p #$log-directory)
            (chown #$log-directory
                   (passwd:uid user) (passwd:gid user))
            (chmod #$log-directory #o755))))))

(define goggles-bot-service-type
  (service-type
   (name 'goggles-bot)
   (extensions (list (service-extension account-service-type
                                        (const %goggles-bot-accounts))
                     (service-extension activation-service-type
                                        goggles-bot-activation)
                     (service-extension shepherd-root-service-type
                                        goggles-bot-shepherd-services)))
   (default-value (goggles-bot-configuration))
   (description "Run Goggles-Bot, the IRC logging robot.")))


;;;
;;; Crash-dump.
;;;

(define %crash-dump-cache-directory
  ;; Directory where Crash-dump stores the reports.
  "/var/cache/crash-dump")

(define %crash-dump-activation
  (with-imported-modules '((guix build utils))
    #~(begin
        (use-modules (guix build utils))
        (let ((user (getpwnam "crash-dump")))
          (mkdir-p #$%crash-dump-cache-directory)
          (chown #$%crash-dump-cache-directory
                 (passwd:uid user) (passwd:gid user))))))

(define crash-dump
  (program-file "crash-dump"
                (with-extensions (list guile-gcrypt guile-webutils
                                       guile-json-4)
                  #~(begin
                      (setvbuf (current-output-port) 'line)
                      (setvbuf (current-error-port) 'line)
                      (format (current-error-port) "Starting crash-dump...~%")

                      (load-compiled
                       #$(computed-file
                          "crash-dump.go"
                          #~(begin
                              (use-modules (system base compile))

                              (compile-file
                               #$(local-file "../../crash-dump.scm")
                               #:output-file #$output))))
                      (crash-dump '("_"
                                    "-p" "2121"
                                    "-o" #$%crash-dump-cache-directory))))))

(define (crash-dump-shepherd-services crash-dump)
  (with-imported-modules (source-module-closure
                          '((gnu build shepherd)
                            (gnu system file-systems)))
    (list (shepherd-service
           (provision '(crash-dump))
           (requirement '(user-processes loopback))
           (documentation "Run Crash-dump.")
           (modules '((gnu build shepherd)
                      (gnu system file-systems)))
           ;; TODO Use the least-authority-wrapper here
           (start #~(make-forkexec-constructor
                     (list #$crash-dump)
                     #:user "crash-dump" #:group "crash-dump"
                     #:log-file "/var/log/crash-dump.log"
                     ;; Run in a UTF-8 locale for proper rendering of the
                     ;; logs.
                     #:environment-variables
                     (list (string-append "GUIX_LOCPATH=" #$glibc-utf8-locales
                                          "/lib/locale")
                           "LC_ALL=en_US.utf8")))
           (stop #~(make-kill-destructor))))))

(define %crash-dump-accounts
  (list (user-account
         (name "crash-dump")
         (group "crash-dump")
         (home-directory "/var/empty")
         (create-home-directory? #f)
         (shell (file-append shadow "/sbin/nologin"))
         (comment "The Crash-dump web server")
         (system? #t))
        (user-group
         (name "crash-dump")
         (system? #t))))

(define crash-dump-service-type
  (service-type
   (name 'crash-dump)
   (extensions (list (service-extension account-service-type
                                        (const %crash-dump-accounts))
                     (service-extension activation-service-type
                                        (const %crash-dump-activation))
                     (service-extension shepherd-root-service-type
                                        crash-dump-shepherd-services)))
   (default-value crash-dump)
   (description "Run a crash dump HTTP web server.")))


;;;
;;; QA Frontpage
;;;

(define-record-type* <qa-frontpage-configuration>
  qa-frontpage-configuration make-qa-frontpage-configuration
  qa-frontpage-configuration?
  (package        qa-frontpage-configuration-package
                  (default qa-frontpage))
  (port           qa-frontpage-configuration-port
                  (default 8765))
  (host           qa-frontpage-configuration-host
                  (default "127.0.0.1"))
  (database       qa-frontpage-configuration-database
                  (default "/var/lib/qa-frontpage/guix_qa_frontpage.db"))
  (submit-builds? qa-frontpage-configuration-submit-builds?
                  (default #f))
  (manage-patch-branches?
   qa-frontpage-configuration-manage-patch-branches?
   (default #f)))

(define (qa-frontpage-shepherd-services config)
  (match-record config <qa-frontpage-configuration>
    (package port host database submit-builds? manage-patch-branches?)

    (define log-directory "/var/log/qa-frontpage")

    (define program/wrapped
      (least-authority-wrapper
       (file-append package "/bin/guix-qa-frontpage")
       #:name "qa-frontpage"
       #:mappings (list (file-system-mapping
                         (source log-directory)
                         (target log-directory)
                         (writable? #t))
                        (file-system-mapping
                         (source "/var/lib/qa-frontpage")
                         (target source)
                         (writable? #t))
                        (file-system-mapping
                         (source "/etc/ssl/certs")
                         (target source))
                        (file-system-mapping
                         (source "/gnu/store")
                         (target source))
                        (file-system-mapping
                         (source (file-append glibc-utf8-locales "/lib/locale"))
                         (target "/run/current-system/locale")))
       #:directory "/var/lib/qa-frontpage"
       #:namespaces (delq 'net %namespaces)
       #:preserved-environment-variables '("GUIX_LOCPATH" "LC_ALL" "HOME"
                                           "GIT_SSL_CAINFO"
                                           "SSL_CERT_DIR" "SSL_CERT_FILE")))

    (list (shepherd-service
           (provision '(qa-frontpage))
           (requirement '(user-processes networking))
           (start #~(make-forkexec-constructor
                     (list
                      ;; TODO: SSH has problems with the least authority wrapper
                      ;; git fetch --prune patches
                      ;; No user exists for uid 1000
                      ;; #$program/wrapped
                      #$(file-append package "/bin/guix-qa-frontpage")
                      #$@(if port
                             #~(#$(simple-format #f "--port=~A" port))
                             '())
                      #$@(if host
                             #~(#$(string-append "--host=" host))
                             '())
                      #$@(if database
                             #~(#$(string-append "--database=" database))
                             '())
                      #$@(if submit-builds?
                             '("--submit-builds")
                             '())
                      #$@(if manage-patch-branches?
                             '("--manage-patch-branches")
                             '()))
                     #:user "qa-frontpage" #:group "qa-frontpage"
                     #:log-file "/var/log/qa-frontpage/main.log"
                     #:directory "/var/lib/qa-frontpage"
                     #:environment-variables
                     (list "GUIX_LOCPATH=/run/current-system/locale"
                           "LC_ALL=en_US.utf8"
                           "HOME=/var/lib/qa-frontpage"
                           "GIT_SSL_CAINFO=/etc/ssl/certs/ca-certificates.crt"
                           "SSL_CERT_DIR=/etc/ssl/certs"
                           "SSL_CERT_FILE=/etc/ssl/certs/ca-certificates.crt")))
           (stop #~(make-kill-destructor))
           (documentation "Run the QA Frontpage.")))))

(define (qa-frontpage-activation config)
  (with-imported-modules '((guix build utils))
    #~(begin
        (use-modules (guix build utils))
        (chmod "/var/lib/qa-frontpage" #o755))))

(define %qa-frontpage-accounts
  (list (user-account
         (name "qa-frontpage")
         (group "qa-frontpage")
         (home-directory "/var/lib/qa-frontpage")
         (shell (file-append shadow "/sbin/nologin"))
         (comment "The QA Frontpage.")
         (system? #t))
        (user-group
         (name "qa-frontpage")
         (system? #t))))

(define qa-frontpage-service-type
  (service-type
   (name 'qa-frontpage)
   (extensions (list (service-extension account-service-type
                                        (const %qa-frontpage-accounts))
                     (service-extension activation-service-type
                                        qa-frontpage-activation)
                     (service-extension shepherd-root-service-type
                                        qa-frontpage-shepherd-services)))
   (default-value (qa-frontpage-configuration))
   (description "Run the QA frontpage.")))


;;;
;;; packages.guix.gnu.org
;;;

(define %guix-packages-website
  (let* ((commit "3abfadab053836be1f14e4c95645488465b342db")
         (version (git-version "0.4.0" "0" commit)))
    (origin
      (method git-fetch)
      (uri (git-reference
            (url "https://codeberg.org/luis-felipe/guix-packages-website.git")
            (commit commit)))
      (file-name (git-file-name "guix-packages-website" version))
      (sha256
       (base32
        "0fsnizb5syx3vc4qf94kc3wpbz38p8y5l3m8sqqi5717s5886j5p")))))

(define-record-type* <guix-packages-website-configuration>
  guix-packages-website-configuration make-guix-packages-website-configuration
  guix-packages-website-configuration?
  (origin         guix-packages-website-configuration-origin
                  (default %guix-packages-website))
  (port           guix-packages-website-configuration-port
                  (default 3000))
  (host           guix-packages-website-configuration-host
                  (default "127.0.0.1")))

(define (guix-packages-website-shepherd-services config)
  (match-record config <guix-packages-website-configuration>
    (origin port host)

    (define program/wrapped
      (least-authority-wrapper
       (program-file
        "wrapped-art"
        (with-extensions (list artanis guile-json-4)
          #~(begin
              (use-modules (srfi srfi-1))
              (let ((script
                     #$(file-append artanis "/bin/art")))
                (for-each
                 (lambda (var lst)
                   (setenv var
                           (string-join
                            (append (take lst 2)
                                    (or (and=> (getenv var)
                                               list)
                                        '()))
                            ":")))
                 '("GUILE_LOAD_PATH"
                   "GUILE_LOAD_COMPILED_PATH")
                 (list %load-path
                       %load-compiled-path))
                (setenv "GUILE_LOAD_PATH"
                        (string-append
                         #$origin ":" (getenv "GUILE_LOAD_PATH")))
                (apply execl
                       script
                       script
                       (cdr (command-line)))))))
       #:name "wrapped-art-for-guix-packages-website"

       ;; TODO I think this approach might be OK, but it's pretty
       ;; terrible at the moment. Artanis seems to require deleting
       ;; and re-creating the .route file at the top level of the
       ;; project directory upon startup, which means that you can't
       ;; just bind mount the source code as read only, then bind
       ;; mount specific directories as read write.
       ;;
       ;; To get around that, specific files and directories in the
       ;; source are bind mounted in to
       ;; /var/lib/guix-packages-website, but that's quite fragile.
       #:mappings (cons* (file-system-mapping
                          (source "/var/lib/guix-packages-website")
                          (target source)
                          (writable? #t))
                         (file-system-mapping
                          (source "/var/cache/guix-packages-website")
                          (target "/var/lib/guix-packages-website/tmp/cache")
                          (writable? #t))
                         (file-system-mapping
                          (source "/var/cache/guix-packages-website")
                          (target "/var/lib/guix-packages-website/sys/i18n/json")
                          (writable? #t))
                         (file-system-mapping
                          (source (file-append glibc-utf8-locales "/lib/locale"))
                          (target "/run/current-system/locale"))
                         (map (lambda (file)
                                (file-system-mapping
                                 (source (file-append origin (string-append "/" file)))
                                 (target (string-append "/var/lib/guix-packages-website/" file))))
                              '("conf" "ENTRY" "icon.svg" "lib" "pub")))
       #:directory "/var/lib/guix-packages-website"
       #:namespaces (delq 'net %namespaces)
       #:preserved-environment-variables
       '("GUIX_LOCPATH" "LC_ALL" "HOME" "GUIX_PACKAGES_WEBSITE_DOMAIN_NAME")))

    (list (shepherd-service
           (provision '(guix-packages-website))
           (requirement '(user-processes))
           (start #~(make-forkexec-constructor
                     (list #$program/wrapped
                           "work"
                           #$@(if port
                                  #~(#$(simple-format #f "--port=~A" port))
                                  '())
                           #$@(if host
                                  #~(#$(string-append "--host=" host))
                                  '()))
                     #:user "guix-packages-website" #:group "guix-packages-website"
                     #:log-file "/var/log/guix-packages-website.log"
                     #:directory "/var/lib/guix-packages-website"
                     #:environment-variables
                     (list "GUIX_LOCPATH=/run/current-system/locale"
                           "LC_ALL=en_US.utf8"
                           "HOME=/var/lib/guix-packages-website"
                           "GUIX_PACKAGES_WEBSITE_DOMAIN_NAME=packages.guix.gnu.org")))
           (stop #~(make-kill-destructor))
           (documentation "Run the Guix Packages website.")))))

(define (guix-packages-website-activation config)
  (let ((cache-directory "/var/cache/guix-packages-website"))
    (with-imported-modules '((guix build utils))
      #~(begin
          (use-modules (guix build utils))
          (mkdir-p #$cache-directory)
          (let ((pw (getpw "guix-packages-website")))
            (chown #$cache-directory
                   (passwd:uid pw) (passwd:gid pw)))))))

(define %guix-packages-website-accounts
  (list (user-account
         (name "guix-packages-website")
         (group "guix-packages-website")
         (home-directory "/var/lib/guix-packages-website")
         (shell (file-append shadow "/sbin/nologin"))
         (comment "The Guix Packages website.")
         (system? #t))
        (user-group
         (name "guix-packages-website")
         (system? #t))))

(define guix-packages-website-service-type
  (service-type
   (name 'guix-packages-website)
   (extensions (list (service-extension account-service-type
                                        (const %guix-packages-website-accounts))
                     (service-extension activation-service-type
                                        guix-packages-website-activation)
                     (service-extension shepherd-root-service-type
                                        guix-packages-website-shepherd-services)))
   (default-value (guix-packages-website-configuration))
   (description "Run the Guix Packages website.")))


;;;
;;; Guix mirroring.
;;;

(define %guix-mirror-accounts
  (list (user-group (name "guix-mirror") (system? #t))
        (user-account
         (name "guix-mirror")
         (group "guix-mirror")
         (system? #t)
         (comment "User for Guix mirror updates")
         (home-directory "/var/lib/guix-mirror")
         (shell (file-append shadow "/sbin/nologin")))))

(define %codeberg-known-hosts
  (plain-file "codeberg-ssh-known-hosts"
              "\
codeberg.org ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIIVIC02vnjFyL+I4RHfvIGNtOgJMe769VTF1VR4EB3ZB
codeberg.org ssh-rsa AAAAB3NzaC1yc2EAAAADAQABAAABAQC8hZi7K1/2E2uBX8gwPRJAHvRAob+3Sn+y2hxiEhN0buv1igjYFTgFO2qQD8vLfU/HT/P/rqvEeTvaDfY1y/vcvQ8+YuUYyTwE2UaVU5aJv89y6PEZBYycaJCPdGIfZlLMmjilh/Sk8IWSEK6dQr+g686lu5cSWrFW60ixWpHpEVB26eRWin3lKYWSQGMwwKv4LwmW3ouqqs4Z4vsqRFqXJ/eCi3yhpT+nOjljXvZKiYTpYajqUC48IHAxTWugrKe1vXWOPxVXXMQEPsaIRc2hpK+v1LmfB7GnEGvF1UAKnEZbUuiD9PBEeD5a1MZQIzcoPWCrTxipEpuXQ5Tni4mN
codeberg.org ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTYAAABBBL2pDxWr18SoiDJCGZ5LmxPygTlPu+cCKSkpqkvCyQzl5xmIMeKNdfdBpfbCGDPoZQghePzFZkKJNR/v9Win3Sc=
"))

(define (update-guix-mirror source target)
  "Return a program that pulls from SOURCE and mirrors it to TARGET."
  (program-file "update-guix-mirror.scm"
                (with-imported-modules '((guix build utils))
                  #~(begin
                      (use-modules (guix build utils))

                      (setenv "PATH"
                              (string-join '(#$(file-append git-minimal
                                                            "/bin")
                                             #$(file-append openssh-sans-x
                                                            "/bin"))
                                           ":"))

                      (setenv "SSL_CERT_FILE"
                              "/etc/ssl/certs/ca-certificates.crt")
                      (setenv "SSL_CERT_DIR" "/etc/ssl/certs")

                      (mkdir-p ".ssh")
                      (copy-file #$%codeberg-known-hosts ".ssh/known_hosts")
                      (chmod ".ssh/known_hosts" #o600)
                      (chmod ".ssh" #o700)

                      (unless (file-exists? "checkout")
                        (invoke "git" "clone" "--mirror"
                                #$source "checkout")
                        (invoke "git" "-C" "checkout"
                                "remote" "add" "mirror" #$target))

                      (invoke "git" "-C" "checkout" "fetch" "origin")
                      (invoke "git" "-C" "checkout" "push" "--mirror"
                              "mirror")))))

(define (guix-mirror-shepherd-services _)
  (list (shepherd-service
         (provision '(update-guix-mirror))
         (requirement '(user-processes networking))
         (modules '((shepherd service timer)))
         (start
          #~(make-timer-constructor
             (cron-string->calendar-event "42 */2 * * *")
             (command '(#$(update-guix-mirror
                           "https://git.savannah.gnu.org/git/guix.git"
                           "git@codeberg.org:guix/guix-mirror.git"))
                      #:user "guix-mirror"
                      #:directory "/var/lib/guix-mirror")
             #:wait-for-termination? #t))
         (stop #~(make-timer-destructor))
         (actions (list shepherd-trigger-action))
         (documentation "Update the repository mirror at Codeberg."))))

(define guix-mirror-service-type
  (service-type (name 'guix-mirror)
                (extensions
                 (list (service-extension shepherd-root-service-type
                                          guix-mirror-shepherd-services)
                       (service-extension account-service-type
                                          (const %guix-mirror-accounts))))
                (description "Update the Guix mirror at Codeberg.")
                (default-value #f)))


;;;
;;; Guix CRAN
;;;

(define guix-cran-job
  #~(job "0 4 * * *" (string-append
                      #$(file-append guix-cran-scripts "/bin/update.sh")
                      " cran")
         #:user "guix-cran"))

(define %guix-cran-accounts
  (list
   (user-group (name "guix-cran") (system? #t))
   (user-account
    (name "guix-cran")
    (group "guix-cran")
    (system? #t)
    (comment "User for Guix CRAN updates")
    (home-directory "/var/lib/guix-cran")
    (shell (file-append shadow "/sbin/nologin")))))

(define-public guix-cran-service-type
  (service-type (name 'guix-cran)
                (extensions
                 (list (service-extension mcron-service-type
                                          (const (list guix-cran-job)))
                       (service-extension account-service-type
                                          (const %guix-cran-accounts))))
                (description
                 "Update the Guix CRAN channel")
                (default-value #f)))

;;;
;;; Guix Bioconductor channel
;;;

;; Run two hours after the guix-cran-job.
(define guix-bioc-job
  #~(job "0 6 * * *" (string-append
                      #$(file-append guix-cran-scripts "/bin/update.sh")
                      " bioc")
         #:user "guix-bioc"))

(define %guix-bioc-accounts
  (list
   (user-group (name "guix-bioc") (system? #t))
   (user-account
    (name "guix-bioc")
    (group "guix-bioc")
    (system? #t)
    (comment "User for Guix Bioconductor updates")
    (home-directory "/var/lib/guix-bioc")
    (shell (file-append shadow "/sbin/nologin")))))

(define-public guix-bioc-service-type
  (service-type (name 'guix-bioc)
                (extensions
                 (list (service-extension mcron-service-type
                                          (const (list guix-bioc-job)))
                       (service-extension account-service-type
                                          (const %guix-bioc-accounts))))
                (description
                 "Update the Guix Bioconductor channel")
                (default-value #f)))
