(use-modules (gnu bootloader)
             (gnu bootloader grub)
             (gnu services base)
             (gnu services mcron)
             (gnu services guix)
             (gnu services ssh)
             (gnu services databases)
             (gnu services monitoring)
             (gnu services cuirass)
             (gnu packages databases)
             (gnu packages web)
             (gnu machine)
             (gnu machine ssh)
             (gnu system)
             (gnu system file-systems)
             (gnu system linux-initrd)
             (guix gexp)
             (guix packages)
             (guix git-download)
             (sysadmin build-machines))

(define %ip-address "141.80.167.187")

;;; XXX: Copied from berlin-nodes.scm.
(define %authorized-guix-keys
  ;; List of authorized 'guix archive' keys.
  (list (local-file "keys/guix/berlin.guixsd.org-export.pub")))


(define node-130-os
  (let ((base-os (berlin-new-build-machine-os
                  130
                  #:authorized-guix-keys %authorized-guix-keys
                  #:emulated-architectures '()
                  #:childhurd? #f
                  #:systems '("x86_64-linux" "i686-linux")
                  #:max-jobs 6
                  #:max-cores 48)))
    (operating-system
      (inherit base-os)
      (services
       (cons*
        (service prometheus-node-exporter-service-type)

        (service guix-data-service-type
                 (guix-data-service-configuration
                  (extra-options
                   '("--postgresql-statement-timeout=120000"
                     "--postgresql-connections=72"
                     "--narinfo-signing-public-key=/etc/guix-data-serivce/signing-key.pub"
                     "--narinfo-signing-private-key=/etc/guix-data-service/signing-key.sec"
                     "--host=0.0.0.0"))
                  (extra-process-jobs-options
                   `("--max-processes=1"
                     "--latest-branch-revision-max-processes=2"
                     "--per-job-parallelism=12"
                     "--inferior-set-environment-variable=GUIX_DOWNLOAD_METHODS=upstream"
                     "--skip-system-tests"
                     ,(simple-format #f "--free-space-requirement=~A"
                                     (* 60 (expt 2 30)))))))

        (service postgresql-service-type
                 (postgresql-configuration
                  (postgresql postgresql-15)
                  (config-file
                   (postgresql-config-file
                    (log-destination "stderr")
                    (hba-file
                     (plain-file "pg_hba.conf"
                                 "
local	all	all			trust
host	all	all	127.0.0.1/32 	md5
host	all	all	::1/128 	md5"))
                    (extra-config
                     '(("session_preload_libraries" "auto_explain")
                       ("auto_explain.log_min_duration" "30000ms")
                       ("log_autovacuum_min_duration" "30s")
                       ("max_connections" 500)
                       ("random_page_cost" 1.0)
                       ("work_mem" "1GB")
                       ("shared_buffers" "1GB")
                       ("effective_cache_size" "28 GB")
                       ("max_worker_processes" 4)
                       ("max_parallel_workers_per_gather" 4)
                       ("vacuum_cost_limit" 10000)
                       ("autovacuum_max_workers" 6)
                       ("autovacuum_vacuum_scale_factor" 0.02)
                       ("autovacuum_vacuum_cost_delay" 0)
                       ("max_parallel_maintenance_workers" 4)
                       ;; ("autovacuum_vacuum_threshold" 0)
                       ("default_statistics_target" 10000)
                       ("effective_io_concurrency" 200)
                       ("logging_collector" #t)
                       ("log_directory" "/var/log/postgresql")))))))

        (modify-services (operating-system-user-services base-os)
          (guix-service-type
           config => (guix-configuration
                      (inherit config)
                      (substitute-urls
                       `("https://bordeaux.guix.gnu.org"
                         "https://ci.guix.gnu.org"
                         ;; So that the data service can
                         ;; substitute from itself
                         "https://data.qa.guix.gnu.org"))
                      (authorized-keys
                       (list
                        (local-file "keys/guix/bordeaux.guix.gnu.org-export.pub")
                        (local-file "keys/guix/berlin.guixsd.org-export.pub")
                        (local-file "keys/guix/data.qa.guix.gnu.org.pub")))))
          (delete cuirass-remote-worker-service-type)
          (delete mcron-service-type)))))))

(list
 (machine
  (operating-system node-130-os)
  (environment managed-host-environment-type)
  (configuration
   (machine-ssh-configuration
    (host-name %ip-address)
    (user (getenv "USER"))
    (build-locally? #t)
    (host-key "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMuCdrMoF25T9ejPLAAcS92b6lVIz5+U0avyYPQTG5NI")
    (system "x86_64-linux")))))

node-130-os
