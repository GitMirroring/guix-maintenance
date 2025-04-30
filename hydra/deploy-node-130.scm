(use-modules (srfi srfi-1)
             (gnu bootloader)
             (gnu bootloader grub)
             (gnu services base)
             (gnu services mcron)
             (gnu services guix)
             (gnu services ssh)
             (gnu services databases)
             (gnu services monitoring)
             (gnu services cuirass)
             (gnu packages sqlite)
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
             (sysadmin people)
             (sysadmin build-machines))

(define %ip-address "141.80.167.187")

;;; XXX: Copied from berlin-nodes.scm.
(define %authorized-guix-keys
  ;; List of authorized 'guix archive' keys.
  (list (local-file "keys/guix/berlin.guixsd.org-export.pub")))

(define %sysadmins
  (list (sysadmin (name "ludo")
                  (full-name "Ludovic Courtès")
                  (ssh-public-key (local-file "keys/ssh/ludo.pub")))
        (sysadmin (name "rekado")
                  (full-name "Ricardo Wurmus")
                  (ssh-public-key (local-file "keys/ssh/rekado.pub")))
        (sysadmin (name "mathieu")
                  (full-name "Mathieu Othacehe")
                  (ssh-public-key
                   (local-file "keys/ssh/mathieu.pub")))
        (sysadmin (name "maxim")
                  (full-name "Maxim Cournoyer")
                  (ssh-public-key (local-file "keys/ssh/maxim.pub")))
        (sysadmin (name "nckx")
                  (full-name "Tobias Geerinckx-Rice")
                  (ssh-public-key (local-file "keys/ssh/nckx.pub")))
        (sysadmin (name "cbaines")
                  (full-name "Christopher Baines")
                  (ssh-public-key (local-file "keys/ssh/cbaines.pub")))
        (sysadmin (name "andreas")
                  (full-name "Andreas Enge")
                  (ssh-public-key (local-file "keys/ssh/andreas.pub")))))

(define (guix-data-service-guix-cleanup guix-data-service)
  (program-file
   "guix-cleanup"
   (with-extensions
       (cons guix-data-service
             (map second (package-transitive-propagated-inputs
                          guix-data-service)))
     #~(begin
         (setvbuf (current-output-port) 'line)
         (setvbuf (current-error-port) 'line)

         (simple-format #t "~A: start: guix-cleanup\n"
                        (strftime "%c" (localtime (current-time))))

         (use-modules (prometheus)
                      ((guix scripts processes) #:select (daemon-sessions))
                      (guix build utils)
                      (guix build syscalls))

         ;; Truncate the WAL so that this doesn't impact the free disk
         ;; space
         (with-exception-handler
             (lambda (exn)
               (simple-format #t "exception truncating WAL: ~A\n" exn))
           (lambda ()
             (invoke
              #$(file-append sqlite "/bin/sqlite3")
              "/var/guix/db/db.sqlite"
              "PRAGMA wal_checkpoint(TRUNCATE);")))

         (with-file-lock/no-wait "/tmp/guix-cleanup-lock"
           (lambda _
             (simple-format #t "~A: skipping: guix-cleanup\n"
                            (strftime "%c" (localtime (current-time)))))
           (let* ((daemon-idle? (null? (daemon-sessions)))
                  (free-space-threshold (* 55 (expt 2 30)))
                  (free-space (free-disk-space "/gnu/store"))
                  (daemon-db-size
                   (stat:size (stat "/var/guix/db/db.sqlite")))
                  (low-free-space?
                   (< free-space free-space-threshold))
                  (large-daemon-db?
                   (> daemon-db-size
                      (* 30
                         (expt 2 30)))))
             (simple-format #t "guix-cleanup: free-space: ~A, daemon-db-size: ~A\n"
                            free-space
                            daemon-db-size)
             (when (or low-free-space?
                       large-daemon-db?)
               (invoke "guix" "gc"))
             (when large-daemon-db?
               (let loop ((attempt 0))
                 (with-exception-handler
                     (lambda (exn)
                       (if (< attempt 30)
                           (begin
                             (sleep 20)
                             (loop (+ 1 attempt)))
                           (simple-format #t "guix-cleanup: giving up vacuuming database\n")))
                   (lambda ()
                     (invoke
                      #$(file-append sqlite "/bin/sqlite3")
                      "/var/guix/db/db.sqlite"
                      "PRAGMA wal_checkpoint(TRUNCATE);")

                     (invoke "guix" "gc" "--vacuum-database"))
                   #:unwind? #t)))

             ;; Just record if something happened
             (when (or low-free-space?
                       large-daemon-db?)
               (let* ((registry (make-metrics-registry
                                 #:namespace "guixdataservicecleanup"))
                      (completion-time-metric
                       (make-gauge-metric registry "guix_cleanup_completion_time")))
                 (metric-set completion-time-metric (current-time))
                 (write-textfile registry
                                 (string-append
                                  "/var/lib/prometheus/node-exporter/"
                                  "guix-data-service-guix-cleanup.prom"))))))))))

(define (guix-data-service-update-included-branches guix-data-service)
  (program-file
   "guix-data-service-update-included-branches"
   (with-extensions
       (cons guix-data-service
             (map second (package-transitive-propagated-inputs
                          guix-data-service)))
       #~(begin
           (use-modules (srfi srfi-1)
                        (srfi srfi-71)
                        (ice-9 match)
                        (web uri)
                        (web client)
                        (web response)
                        (squee)
                        (json)
                        (guix-data-service database)
                        (guix-data-service model utils))

           (setvbuf (current-output-port) 'line)
           (setvbuf (current-error-port) 'line)

           (simple-format #t "~A: start: guix-data-service-update-included-branches\n"
                          (strftime "%c" (localtime (current-time))))

           (with-postgresql-connection
            "update-included-branches"
            (lambda (conn)
              (define (take* lst n)
                (if (< (length lst) n)
                    lst
                    (take lst n)))

              (let ((response
                     body
                     (http-get
                      (string->uri "https://qa.guix.gnu.org/branches.json")
                      #:streaming? #t)))
                (unless (= (response-code response)
                           200)
                  (error
                   (simple-format #f "response not 200: ~A"
                                  (response-code response))))

                (let* ((json-body (json->scm body))
                       (branch-names
                        (cons
                         "master"
                         (take*
                          (filter-map (lambda (branch)
                                        (if (assoc-ref branch "issue_number")
                                            (assoc-ref branch "name")
                                            #f))
                                      (vector->list
                                       (assoc-ref json-body "branches")))
                          2)))
                       (db-branch-names
                        (match (exec-query
                                conn
                                "
SELECT included_branches FROM git_repositories WHERE label = 'guix'")
                          (((branches))
                           (if branches
                               (parse-postgresql-array-string branches)
                               '())))))

                  (if (lset= string=?
                             branch-names
                             db-branch-names)
                      (simple-format #t "no need to update branch names\n")

                      (begin
                        (exec-query
                         conn
                         (string-append
                          "
UPDATE git_repositories SET included_branches = ARRAY["
                          (string-join (map quote-string branch-names)
                                       ",")
                          "]
WHERE label = 'guix'"))
                        (simple-format #t "updated included branches to ~A\n"
                                       branch-names)))))))))
   #:guile
   (car
    (assoc-ref (package-native-inputs guix-data-service)
               "guile"))))

(define (guix-data-service-derivation-cleanup guix-data-service)
  (program-file
   "guix-data-service-derivation-cleanup"
   (with-extensions
       (cons guix-data-service
             (map second (package-transitive-propagated-inputs
                          guix-data-service)))
     #~(begin
         (setvbuf (current-output-port) 'line)
         (setvbuf (current-error-port) 'line)

         (simple-format #t "~A: start: guix-data-service-derivation-cleanup\n"
                        (strftime "%c" (localtime (current-time))))
         (use-modules (prometheus)
                      (guix-data-service data-deletion))
         (begin
           (delete-unreferenced-derivations)

           (let* ((registry (make-metrics-registry
                             #:namespace "guixdataservicecleanup"))
                  (completion-time-metric
                   (make-gauge-metric registry "derivation_completion_time")))
             (metric-set completion-time-metric (current-time))
             (write-textfile registry
                             (string-append
                              "/var/lib/prometheus/node-exporter/"
                              "guix-data-service-derivation-cleanup.prom"))))))
   #:guile
   (car
    (assoc-ref (package-native-inputs guix-data-service)
               "guile"))))

(define (guix-data-service-nars-cleanup guix-data-service)
  (program-file
   "guix-data-service-nars-cleanup"
   (with-extensions
       (cons guix-data-service
             (map second (package-transitive-propagated-inputs
                          guix-data-service)))
     #~(begin
         (setvbuf (current-output-port) 'line)
         (setvbuf (current-error-port) 'line)

         (simple-format #t "~A: start: guix-data-service-nars-cleanup\n"
                        (strftime "%c" (localtime (current-time))))
         (use-modules (prometheus)
                      (guix-data-service data-deletion))
         (begin
           (delete-nars-for-unknown-store-paths)

           (let* ((registry (make-metrics-registry
                             #:namespace "guixdataservicecleanup"))
                  (completion-time-metric
                   (make-gauge-metric registry "nars_completion_time")))
             (metric-set completion-time-metric (current-time))
             (write-textfile registry
                             (string-append
                              "/var/lib/prometheus/node-exporter/"
                              "guix-data-service-nars-cleanup.prom"))))))
   #:guile
   (car
    (assoc-ref (package-native-inputs guix-data-service)
               "guile"))))

(define (guix-data-service-branch-cleanup guix-data-service)
  (program-file
   "guix-data-service-branch-cleanup"
   (with-extensions
       (cons guix-data-service
             (map second (package-transitive-propagated-inputs
                          guix-data-service)))
     #~(begin
         (setvbuf (current-output-port) 'line)
         (setvbuf (current-error-port) 'line)

         (simple-format #t "~A: start: guix-data-service-branch-cleanup\n"
                        (strftime "%c" (localtime (current-time))))
         (use-modules (srfi srfi-71)
                      (squee)
                      (ice-9 match)
                      (prometheus)
                      (guix-data-service database)
                      (guix-data-service data-deletion)
                      (guix-data-service model git-repository)
                      (guix-data-service model package-derivation-by-guix-revision-range))
         (begin
           (define delete-revisions-from-branch
             (@@ (guix-data-service data-deletion) delete-revisions-from-branch))

           (delete-data-for-all-deleted-branches)
           (with-exception-handler
               (lambda (exn)
                 (simple-format
                  #t "failed deleting revisions except most recent: ~A\n"
                  exn))
             (lambda ()
               (delete-revisions-for-all-branches-except-most-recent-n 200))
             #:unwind? #t)

           (with-postgresql-connection
            "data-deletion"
            (lambda (conn)
              (for-each
               (match-lambda
                 ((git-repository-id branch-name)

                  (let* ((included-branches
                          excluded-branches
                          (select-includes-and-excluded-branches-for-git-repository
                           conn
                           (string->number git-repository-id)))
                         (excluded-branch?
                          (branch-in-list? excluded-branches branch-name)))
                    (when (or excluded-branch?
                              (and (not (NULL? included-branches))
                                   (not (branch-in-list? included-branches
                                                         branch-name))))
                      (simple-format #t "deleting ~A\n" branch-name)
                      (delete-data-for-branch conn
                                              (string->number git-repository-id)
                                              branch-name)))

                  ;; We want to delete all revisions prior to the
                  ;; latest processed revision
                  (let ((commits
                         (map
                          car
                          (exec-query
                           conn
                           "
SELECT commit
FROM git_commits
INNER JOIN git_branches
  ON git_branches.id = git_commits.git_branch_id
 AND git_branches.git_repository_id = $1
 AND git_branches.name = $2
WHERE git_commits.datetime < (
  SELECT datetime
  FROM git_commits
  INNER JOIN git_branches
    ON git_branches.id = git_commits.git_branch_id
   AND git_branches.git_repository_id = $1
   AND git_branches.name = $2
  INNER JOIN load_new_guix_revision_jobs
    ON load_new_guix_revision_jobs.commit = git_commits.commit
   AND load_new_guix_revision_jobs.git_repository_id = $1
  ORDER BY CASE WHEN load_new_guix_revision_jobs.succeeded_at IS NULL THEN 0
           ELSE 1
           END DESC,
           datetime DESC
  LIMIT 1
)
  AND commit != ''
ORDER BY datetime DESC"
                           (list git-repository-id
                                 branch-name)))))
                    (unless (null? commits)
                      (simple-format
                       #t
                       "deleting ~A commits from ~A\n"
                       (length commits)
                       branch-name)
                      (delete-revisions-from-branch
                       conn
                       (string->number git-repository-id)
                       branch-name
                       ;; Delete the "branch deleted" commits as well
                       ;; TODO Handle this better
                       (cons "" commits))

                      (simple-format
                       #t
                       "repopulating package_derivations_by_guix_revision_range\n")
                      (insert-guix-revision-package-derivation-entries
                       conn
                       git-repository-id
                       branch-name)))))
               (exec-query
                conn
                ;; TODO Don't hardcode repository id's here
                "
SELECT git_repository_id, name
FROM git_branches
WHERE
    (git_repository_id = 2 AND name LIKE 'issue-%')
  OR
    (git_repository_id = 1 AND name NOT LIKE 'master')
ORDER BY id ASC"))))

           (let* ((registry (make-metrics-registry
                             #:namespace "guixdataservicecleanup"))
                  (completion-time-metric
                   (make-gauge-metric registry "branch_completion_time")))
             (metric-set completion-time-metric (current-time))
             (write-textfile registry
                             (string-append
                              "/var/lib/prometheus/node-exporter/"
                              "guix-data-service-branch-cleanup.prom"))))))
   #:guile
   (car
    (assoc-ref (package-native-inputs guix-data-service)
               "guile"))))

(define mcron-service-configuration
  (mcron-configuration
   (jobs
    (list
     #~(job "0 * * * *"
            #$(guix-data-service-guix-cleanup guix-data-service))
     #~(job "2 * * * *"
            #$(file-append
               sqlite
               "/bin/sqlite3 /var/guix/db/db.sqlite \"PRAGMA wal_checkpoint(TRUNCATE);\""))
     #~(job "0 1 * * 1"
            "rm -r /var/lib/guix-data-service/.cache/guix/substitute/*")
     #~(job "0 1 * * 1"
            "rm -r /var/log/postgresql/postgres*")
     #~(job "0 0 * * *"
            #$(guix-data-service-branch-cleanup guix-data-service))
     #~(job "0 8 * * *"
            #$(guix-data-service-branch-cleanup guix-data-service))
     #~(job "0 16 * * *"
            #$(guix-data-service-branch-cleanup guix-data-service))
     #~(job "0 1 * * *"
            #$(guix-data-service-nars-cleanup guix-data-service))
     #~(job "0 * * * *"
            #$(guix-data-service-update-included-branches guix-data-service))
     #~(job "0 2 * * 0"
            #$(guix-data-service-derivation-cleanup guix-data-service))))))


(define node-130-os
  (let ((base-os (berlin-new-build-machine-os
                  130
                  #:authorized-guix-keys %authorized-guix-keys
                  #:emulated-architectures '()
                  #:childhurd? #f
                  #:systems '("x86_64-linux" "i686-linux"))))
    (operating-system
      (inherit base-os)
      (services
       (cons*
        (service prometheus-node-exporter-service-type)

        (simple-service
         'data-qa-host
         hosts-service-type
         (list (host "141.80.167.186" "data.qa.guix.gnu.org")))

        (service guix-data-service-type
                 (guix-data-service-configuration
                  (extra-options
                   '("--postgresql-statement-timeout=120000"
                     "--postgresql-connections=72"
                     "--narinfo-signing-public-key=/etc/guix-data-service/signing-key.pub"
                     "--narinfo-signing-private-key=/etc/guix-data-service/signing-key.sec"
                     "--host=0.0.0.0"
                     "--secret-key-base-file=/etc/guix-data-service/secret-key-base"))
                  (extra-process-jobs-options
                   `("--max-processes=1"
                     "--latest-branch-revision-max-processes=2"
                     "--per-job-parallelism=12"
                     "--inferior-set-environment-variable=GUIX_DOWNLOAD_METHODS=upstream"
                     "--skip-system-tests"
                     ,(string-append
                       "--ignore-systems="
                       (string-join
                        '("powerpc-linux"
                          "mips64el-linux")
                        ","))
                     ,(string-append
                       "--ignore-targets="
                       (string-join
                        '("avr"
                          "i686-w64-mingw32"
                          "mips64el-linux-gnu"
                          "or1k-elf"
                          "powerpc64le-linux-gnu"
                          "powerpc64-linux-gnu"
                          "powerpc-linux-gnu"
                          "x86_64-linux-gnux32"
                          "xtensa-ath9k-elf")
                        ","))
                     ,(simple-format #f "--free-space-requirement=~A"
                                     (* 50 (expt 2 30)))
                     ,(simple-format #f "--timeout=~A"
                                     (* 60 60 24))))
                  (git-repositories
                   '(((id . 1)
                      (label . "guix")
                      (url . "https://git.savannah.gnu.org/git/guix.git")
                      (cgit_url_base . "https://git.savannah.gnu.org/cgit/guix.git/")
                      (x_git_repo_header . "guix")
                      (excluded_branches . #("keyring" "/wip-.*/" "/version-.*/"))
                      (fetch_with_authentication . #t)
                      (query_substitutes . #t)
                      (poll_interval . 600)
                      (job_priority . 1))
                     ((id . 2)
                      (label . "guix-patches")
                      (url . "https://git.qa.guix.gnu.org/git/guix-patches")
                      (cgit_url_base . "https://git.qa.guix.gnu.org/guix-patches/")
                      (x_git_repo_header . "guix-patches")
                      (excluded_branches . #("master"))
                      (fetch_with_authentication . #f)
                      (query_substitutes #f)
                      (poll_interval . 60)
                      (job_priority . 0))))
                  (build-servers
                   `(((id . 1)
                      (url . "https://ci.guix.gnu.org/")
                      (lookup_all_derivations . #t)
                      (lookup_builds . #t)
                      (systems-and-targets
                       . (("x86_64-linux" . "")
                          ("i686-linux" . "")
                          ("aarch64-linux" . "")
                          ("armhf-linux" . "")
                          ("powerpc64le-linux" . "")
                          ("i586-gnu" . "")
                          ("riscv64-linux" . "")
                          ("x86_64-linux" . "i586-pc-gnu")
                          ("x86_64-linux" . "mips64el-linux-gnu")
                          ("x86_64-linux" . "aarch64-linux-gnu")
                          ("x86_64-linux" . "powerpc64le-linux-gnu")
                          ("x86_64-linux" . "riscv64-linux-gnu")
                          ("x86_64-linux" . "x86_64-w64-mingw32")
                          ("x86_64-linux" . "arm-linux-gnueabihf")
                          ("x86_64-linux" . "i686-w64-mingw32")
                          ("x86_64-linux" . "powerpc-linux-gnu"))))
                     ((id . 2)
                      (url . "https://bordeaux.guix.gnu.org/")
                      (lookup_all_derivations . #t)
                      (lookup_builds . #t)
                      (systems-and-targets
                       . (("x86_64-linux" . "")
                          ("i686-linux" . "")
                          ("aarch64-linux" . "")
                          ("armhf-linux" . "")
                          ("powerpc64le-linux" . "")
                          ("i586-gnu" . "")
                          ("riscv64-linux" . "")
                          ("x86_64-linux" . "i586-pc-gnu")
                          ("x86_64-linux" . "mips64el-linux-gnu")
                          ("x86_64-linux" . "aarch64-linux-gnu")
                          ("x86_64-linux" . "powerpc64le-linux-gnu")
                          ("x86_64-linux" . "riscv64-linux-gnu")
                          ("x86_64-linux" . "x86_64-w64-mingw32")
                          ("x86_64-linux" . "arm-linux-gnueabihf")
                          ("x86_64-linux" . "i686-w64-mingw32")
                          ("x86_64-linux" . "powerpc-linux-gnu")))
                      (token-seeds . ("token1")))))))

        (extra-special-file
         "/usr/bin/guix-data-service-branch-cleanup"
         (guix-data-service-branch-cleanup guix-data-service))
        (extra-special-file
         "/usr/bin/guix-data-service-nars-cleanup"
         (guix-data-service-nars-cleanup guix-data-service))
        (extra-special-file
         "/usr/bin/guix-data-service-derivation-cleanup"
         (guix-data-service-derivation-cleanup guix-data-service))
        (extra-special-file
         "/usr/bin/guix-data-service-guix-cleanup"
         (guix-data-service-guix-cleanup guix-data-service))
        (extra-special-file
         "/usr/bin/guix-data-service-update-included-branches"
         (guix-data-service-update-included-branches guix-data-service))

        (service mcron-service-type
                 mcron-service-configuration)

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
          (sysadmin-service-type
           config => %sysadmins)
          (guix-service-type
           config => (guix-configuration
                      ;; Don't inherit so avoid build machine specific
                      ;; configuration
                      (substitute-urls
                       `("https://bordeaux.guix.gnu.org"
                         "https://ci.guix.gnu.org"
                         ;; So that the data service can substitute
                         ;; from itself
                         "https://data.qa.guix.gnu.org"))
                      (authorized-keys
                       (list
                        (local-file "keys/guix/bordeaux.guix.gnu.org-export.pub")
                        (local-file "keys/guix/berlin.guixsd.org-export.pub")
                        (local-file "keys/guix/data.qa.guix.gnu.org.pub")))
                      (build-accounts 64)
                      (max-silent-time (* 60 60 1))
                      (timeout (* 60 60 16))
                      (extra-options
                       (list "--max-jobs" "4" "--cores" "42"))))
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
