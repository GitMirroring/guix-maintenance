(define harbourfront
  (build-machine
    (name "harbourfront.guixsd.org")
    (system "x86_64-linux")
    (user "bayfront")
    (host-key "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBfd3VZqyoKoZG3X772eDBrN2MPhnNDDnVA34hpf0f9b root@(none)")
    (parallel-builds 3)
    (speed 1.0)))
    
(define harbourfront-i686
  (build-machine (inherit harbourfront)
    (system "i686-linux")))

(define redhill
  (build-machine
    (name "redhill.guixsd.org")
    (port 9022)
    (system "armhf-linux")
    (user "bayfront")
    (host-key "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIM+FYr1NUTsXrJgquSTMz0Izkqw3ob7pCU+JPFHgEhHa root@redhill")
    (parallel-builds 3)
    (speed 1.0)))
 
(list
  harbourfront
  harbourfront-i686
  redhill
)

