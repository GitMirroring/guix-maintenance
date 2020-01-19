;; "guix deploy" configuration file for the build machines of the compile
;; farm hosted at the MDC, Berlin.

(use-modules (sysadmin build-machines)
             (sysadmin people)
             (srfi srfi-1))

(define %ids '(4
               ;; 5 -> dead
               6 8 9 10 11 12 13 14 15 16
               ;;17 -> no route
               18 19 20 21 22 23 24 25 26))

(define (system-for id)
  (berlin-build-machine-os id
                           #:emulated-architectures
                           (if (memv id (take %ids 10))
                               `("arm" "aarch64")
                               '())))

(define (id->ip id)
  (format #f "141.80.167.~d" (+ 131 id)))


(define %new-ids
 (delete 114 (iota 26 104 1)))
(define (new-system-for id)
  (berlin-new-build-machine-os id
                               #:emulated-architectures
                               '("arm" "aarch64")))

(append
 (map (lambda (id)
        (machine
         (operating-system (system-for id))
         (environment managed-host-environment-type)
         (configuration (machine-ssh-configuration
                         (system "x86_64-linux")
                         (host-name (id->ip id))))))
      %ids)
 (map (lambda (id)
        (machine
         (operating-system (new-system-for id))
         (environment managed-host-environment-type)
         (configuration (machine-ssh-configuration
                         (system "x86_64-linux")
                         (host-name (format #f "141.80.167.~d" (+ id 57)))))))
      %new-ids))
