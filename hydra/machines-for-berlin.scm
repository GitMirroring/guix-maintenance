;; Install this file as /etc/guix/machines.scm on berlin.guixsd.org

;; Hosted at the MDC, rack A2
(define mdc-01
  (build-machine
   (name "141.80.181.41")
   (user "hydra")
   (system "x86_64-linux")
   (host-key "ssh-rsa AAAAB3NzaC1yc2EAAAAEJly77QAAAQEA9YhQax5gMmeDnl/i+2BUWw8zPTc1B4Ltdx6Wzvh/ZfhCvM/TDRbxKa3sq1w0PIsGqONtMJi3gZHRA1+0M55ha7HUs8TLQg8IKt2s+eiQ6mCDux/2ZwKu/C3MSSOqo1K+2sizGBS4yS8ncwr52rLfa5y2GzSUOjlk1LsrKwYInL4oaVcckboZVc8JKuYMRoYk2sAuGGELmtWA5fAXadIrSlh9LBT1Y74taQRt/UTtY0FeRj2qCqMECwH0585+5T0quO1HIqszeE4Epuuf9xaHenkH6ycT93HlulU8sDhU/mau4nCFHVHr311a3fLl3kBopSZZTcYLKv70cRLZ21mcWw== root@(none)")
   (speed 2)
   (parallel-builds 2)))

(define mdc-01-i686
  (build-machine (inherit mdc-01)
    (system "i686-linux")
    (parallel-builds 2)))

(list mdc-01 mdc-01-i686)
