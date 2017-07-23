;; OS configuration for "berlin", the frontend of the compile farm
;; hosted at the MDC.

(use-modules (gnu) (guix) (sysadmin people))
(use-service-modules base networking admin mcron shepherd ssh web cuirass)
(use-package-modules admin certs emacs linux ssh tls vim package-management
                     web wget ci version-control)

;; FIXME: This only adds the environment variables GIT_SSL_CAINFO and
;; GIT_EXEC_PATH, which are needed for cuirass to fetch sources via HTTPS.
(define (hacked-cuirass-shepherd-service config)
  "Return a <shepherd-service> for the Cuirass service with CONFIG."
  (and
   (cuirass-configuration? config)
   (let ((cuirass          ((@@ (gnu services cuirass) cuirass-configuration-cuirass) config))
         (cache-directory  ((@@ (gnu services cuirass) cuirass-configuration-cache-directory) config))
         (log-file         ((@@ (gnu services cuirass) cuirass-configuration-log-file) config))
         (user             ((@@ (gnu services cuirass) cuirass-configuration-user) config))
         (group            ((@@ (gnu services cuirass) cuirass-configuration-group) config))
         (interval         ((@@ (gnu services cuirass) cuirass-configuration-interval) config))
         (database         ((@@ (gnu services cuirass) cuirass-configuration-database) config))
         (port             ((@@ (gnu services cuirass) cuirass-configuration-port) config))
         (specs            ((@@ (gnu services cuirass) cuirass-configuration-specifications) config))
         (use-substitutes? ((@@ (gnu services cuirass) cuirass-configuration-use-substitutes?) config))
         (one-shot?        ((@@ (gnu services cuirass) cuirass-configuration-one-shot?) config))
         (load-path        ((@@ (gnu services cuirass) cuirass-configuration-load-path) config)))
     (list (shepherd-service
            (documentation "Run Cuirass.")
            (provision '(cuirass))
            (requirement '(guix-daemon networking))
            (start #~(make-forkexec-constructor
                      (list (string-append #$cuirass "/bin/cuirass")
                            "--cache-directory" #$cache-directory
                            "--specifications"
                            #$(scheme-file "cuirass-specs.scm" specs)
                            "--database" #$database
                            "--port" #$(number->string port)
                            "--interval" #$(number->string interval)
                            #$@(if use-substitutes? '("--use-substitutes") '())
                            #$@(if one-shot? '("--one-shot") '())
                            #$@(if (null? load-path) '()
                                   `("--load-path" ,(string-join load-path ":"))))
                      #:environment-variables
                      (list "GIT_SSL_CAINFO=/run/current-system/profile/etc/ssl/certs/ca-certificates.crt"
                            "GIT_EXEC_PATH=/run/current-system/profile/libexec/git-core/")
                      #:user #$user
                      #:group #$group
                      #:log-file #$log-file))
            (stop #~(make-kill-destructor)))))))

(define hacked-cuirass-service-type
  (service-type
   (name 'cuirass)
   (extensions
    (list
     (service-extension profile-service-type      ;for 'info cuirass'
                        (compose list (@@ (gnu services cuirass) cuirass-configuration-cuirass)))
     (service-extension rottlog-service-type (@@ (gnu services cuirass) cuirass-log-rotations))
     (service-extension activation-service-type (@@ (gnu services cuirass) cuirass-activation))
     (service-extension shepherd-root-service-type hacked-cuirass-shepherd-service)
     (service-extension account-service-type (@@ (gnu services cuirass) cuirass-account))))))

(define %sysadmins
  ;; The sysadmins.
  (list (sysadmin (name "ludo")
                  (full-name "Ludovic Courtès")
                  (lsh-public-key (local-file "keys/lsh/ludo.pub")))
        (sysadmin (name "rekado")
                  (full-name "Ricardo Wurmus")
                  (lsh-public-key (local-file "keys/lsh/rekado.pub")))
        (sysadmin (name "andreas")
                  (full-name "Andreas Enge")
                  (lsh-public-key (local-file "keys/lsh/andreas.pub")))
        ;; (sysadmin (name "bi-admin")
        ;;           (full-name "MDC admin")
        ;;           (lsh-public-key (local-file "keys/lsh/bi-admin.pub")))
        ))


(define %gc-job
  ;; The garbage collection mcron job, once per day.
  #~(job '(next-hour '(4))
         (string-append #$guix "/bin/guix gc -F80G")))

(define %certbot-job
  ;; Attempt to renew the Let's Encrypt certificate twice a week.
  #~(job (lambda (now)
           (next-day-from (next-hour-from now '(3))
                          '(2 5)))
         (string-append #$certbot "/bin/certbot renew")))

(define %guix-daemon-config
  (guix-configuration
   ;; Disable substitutes altogether.
   (use-substitutes? #f)
   (substitute-urls '())
   (authorized-keys '())
   (max-silent-time 7200)
   (timeout (* 4 max-silent-time))

   (extra-options '("--max-jobs=5" "--cores=4" ;we have 8 cores
                    "--cache-failures"
                    "--gc-keep-outputs" "--gc-keep-derivations"))))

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
                          #$(local-file "nginx/html" #:recursive? #t)))))))

(define %nginx-mime-types
  ;; Provide /etc/nginx/mime.types (and a bunch of other files.)
  (simple-service 'nginx-mime.types
                  etc-service-type
                  `(("nginx" ,(file-append nginx "/share/nginx/conf")))))

(define %nginx-cache-activation
  ;; Make sure /var/cache/nginx exists on the first run.
  (simple-service 'nginx-/var/cache/nginx
                  activation-service-type
                  (with-imported-modules '((guix build utils))
                    #~(begin
                        (use-modules (guix build utils))
                        (mkdir-p "/var/cache/nginx")))))


;;;
;;; Cuirass.
;;;

(define %cuirass-specs
  ;; Cuirass specifications to build Guix.
  #~(list `((#:name . "guix")
            ;; FIXME: The campus firewall blocks access to git://
            (#:url . "https://git.savannah.gnu.org/git/guix.git")
            (#:load-path . ".")

            ;; FIXME: Currently this must be an absolute file name because
            ;; the 'evaluate' command of Cuirass loads it with
            ;; 'primitive-load'.
            ;; Use our own variant of Cuirass' 'examples/gnu-system.scm'.
            (#:file . #$(local-file "cuirass-jobs.scm"))
            (#:no-compile? #t)      ;don't try to run ./bootstrap etc.

            (#:proc . hydra-jobs)
            (#:arguments (subset . "all"))
            (#:branch . "master"))))


;;;
;;; Operating system.
;;;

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
           .88     t  :     Welcome to berlin!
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

  5. Notify ricardo.wurmus@mdc-berlin.de or rekado@elephly.net when the
     machine doesn't respond.  Only Ricardo has access to the serial console
     to reset the machine.

Happy hacking!\n"))


(operating-system
  (host-name "berlin.guixsd.org")
  (timezone "Europe/Berlin")
  (locale "en_US.utf8")

  ;; Allow access through the serial console at 141.80.113.141; the
  ;; management interface can only be accessed through selected
  ;; servers within the MDC campus network.
  (kernel-arguments '("console=tty0"
                      "console=ttyS1,9600n8"))

  ;; The SunFire X2200 M2 servers need this kernel module for their
  ;; disk controllers.
  (initrd (lambda (fs . args)
            (apply base-initrd fs
                   #:extra-modules (list "sata_nv")
                   args)))

  ;; Show the GRUB menu on the serial interface.
  (bootloader (grub-configuration (device "/dev/sda")
                                  (terminal-inputs '(serial))
                                  (terminal-outputs '(serial))))

  ;; Just a single disk, no RAID :-/
  (file-systems (cons (file-system
                        (device "my-root")
                        (title 'label)
                        (mount-point "/")
                        (type "ext4"))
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
                   jnettop lm-sensors openssh
                   ;; This is needed to set GIT_SSL_CAINFO allowing
                   ;; Cuirass to fetch sources via HTTPS.
                   git nss-certs
                   %base-packages))

  (services (cons*
             (service sysadmin-service-type %sysadmins)

             ;; TODO: configure the second network interface once it's
             ;; hooked up to the switch.
             (static-networking-service "enp6s4f0"
                                        "141.80.181.40"
                                        #:netmask "255.255.255.0"
                                        #:gateway "141.80.181.1")
             (lsh-service #:port-number 22)

             ;; Allow login over serial console.
             (agetty-service (agetty-configuration
                              (tty "ttyS1")
                              (baud-rate "9600")))

             ;; The Web service.
             (service guix-publish-service-type
                      (guix-publish-configuration
                       (port 3000)
                       (cache "/var/cache/guix/publish")
                       (ttl (* 45 24 3600))
                       (compression-level 9)
                       (workers 8)))

             (nginx-service #:config-file
                            (file-append %nginx-config
                                         "/berlin.conf"))
             %nginx-mime-types
             %nginx-cache-activation

             (service hacked-cuirass-service-type
                      (cuirass-configuration
                       (interval (* 5 60))
                       (specifications %cuirass-specs)))

             ;; Make SSH and HTTP/HTTPS available over Tor.
             (tor-hidden-service "http"
                                 '((22 "127.0.0.1:22")
                                   (80 "127.0.0.1:80")
                                   (443 "127.0.0.1:443")))
             (tor-service)

             ;; Cron and log rotation.
             (service rottlog-service-type (rottlog-configuration))
             (service mcron-service-type
                      (mcron-configuration
                       (jobs (list %gc-job %certbot-job))))

             firewall-service

             (modify-services %base-services
               ;; Disable substitutes altogether.
               (guix-service-type config => %guix-daemon-config)
               (login-service-type
                config => (login-configuration
                           (inherit config)
                           (motd %motd)))))))
