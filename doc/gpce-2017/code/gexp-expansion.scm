(use-modules (guix))

;;!begin-condensed
#~(list (string-append #$imagemagick "/bin/convert")
        (string-append #$emacs "/bin/emacs"))
;;!end-condensed

;;!begin-gexp-without-reader-macro
(gexp (list (string-append (ungexp imagemagick)
                           "/bin/convert")
            (string-append (ungexp emacs)
                           "/bin/emacs")))
;;!end-gexp-without-reader-macro

;;!begin-expansion
(let ((references
       (list (gexp-input imagemagick)
             (gexp-input emacs)))
      (proc (lambda (a b)
              (list 'list
                    (list 'string-append a
                          "/bin/convert")
                    (list 'string-append b
                          "/bin/emacs")))))
  (make-gexp references proc))
;;!end-expansion

;;!begin-staged-sexp
(list (string-append "/gnu/store/65qrc…-imagemagick-6.9"
                     "/bin/convert")
      (string-append "/gnu/store/825n3…-emacs-25.2"
                     "/bin/emacs"))
;;!end-staged-sexp
