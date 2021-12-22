(define (website-services)
  "Return the list of Guix website services."
  (list
   ;; Runnning guix.gnu.org.
   (service static-web-site-service-type
            (list (static-web-site-configuration
                   (git-url
                    "https://git.savannah.gnu.org/git/guix/guix-artwork.git")
                   (directory "/srv/guix.gnu.org")
                   (build-file "website/.guix.scm"))

                  ;; Manual for the latest stable release.
                  (static-web-site-configuration
                   (git-url "https://git.savannah.gnu.org/git/guix.git")
                   (git-ref '(branch . "version-1.3.0"))
                   (period (* 24 3600))           ;check once per day
                   (directory "/srv/guix-manual")
                   (build-file "doc/build.scm")
                   (environment-variables
                    '(("GUIX_MANUAL_VERSION" . "1.3.0")
                      ("GUIX_WEB_SITE_URL" . "/"))))

                  ;; Manual for 'master'.
                  (static-web-site-configuration
                   (git-url "https://git.savannah.gnu.org/git/guix.git")
                   (directory "/srv/guix-manual-devel")

                   ;; XXX: Use a different cache directory to work around
                   ;; the fact that (guix git) would use a same-named
                   ;; checkout directory for 'master' and for the branch
                   ;; above.  Since both mcron jobs run at the same time,
                   ;; they would end up using one branch or the other, in
                   ;; a non-deterministic way.
                   (cache-directory "guix-master-manual")

                   (build-file "doc/build.scm")
                   (environment-variables
                    '(("GUIX_WEB_SITE_URL" . "/"))))

                  ;; Cookbook for 'master'.
                  (static-web-site-configuration
                   (git-url "https://git.savannah.gnu.org/git/guix.git")
                   (directory "/srv/guix-cookbook")

                   ;; XXX: Use a different cache directory (see above).
                   (cache-directory "guix-cookbook-master")

                   (build-file "doc/build.scm")
                   (environment-variables
                    '(("GUIX_MANUAL" . "guix-cookbook")
                      ("GUIX_WEB_SITE_URL" . "/"))))))

   ;; TODO: Add the manuals of Cuirass and GWL.

   ;; The bootstrappable.org web site.
   (service static-web-site-service-type
            (list (static-web-site-configuration
                   (git-url
                    "https://git.savannah.gnu.org/git/guix/bootstrappable.git")
                   (period (* 24 3600))           ;check once per day
                   (directory "/srv/bootstrappable.org"))))

   ;; GWL web site.
   (service gwl-web-service-type)))
