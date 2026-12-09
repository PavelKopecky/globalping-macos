## Globalping: `DNS` from World
### Target: jsdelivr.com

#### Tokyo, JP, AS - Oracle (AS31898)
Time: `2 ms`&nbsp;&nbsp;&nbsp;Answers: `2`&nbsp;&nbsp;&nbsp;Status: `NOERROR`
```
; <<>> DiG 9.18.49-1~deb12u2-Debian <<>> -t A jsdelivr.com -p 53 -4 +timeout=3 +tries=2 +nofail +nocookie +nosplit +nsid +trace +comments
;; global options: +cmd
;; Got answer:
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 60247
;; flags: qr rd ra; QUERY: 1, ANSWER: 13, AUTHORITY: 0, ADDITIONAL: 1

;; OPT PSEUDOSECTION:
; EDNS: version: 0, flags: do; udp: 65494
;; ANSWER SECTION:
.			518399	IN	NS	f.root-servers.net.
.			518399	IN	NS	g.root-servers.net.
.			518399	IN	NS	h.root-servers.net.
.			518399	IN	NS	i.root-servers.net.
.			518399	IN	NS	j.root-servers.net.
.			518399	IN	NS	k.root-servers.net.
.			518399	IN	NS	l.root-servers.net.
.			518399	IN	NS	m.root-servers.net.
.			518399	IN	NS	a.root-servers.net.
.			518399	IN	NS	b.root-servers.net.
.			518399	IN	NS	c.root-servers.net.
.			518399	IN	NS	d.root-servers.net.
.			518399	IN	NS	e.root-servers.net.

;; Received 239 bytes from 127.0.0.53#53(127.0.0.53) in 2 ms

;; Got answer:
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 4068
;; flags: qr; QUERY: 1, ANSWER: 0, AUTHORITY: 15, ADDITIONAL: 27

;; OPT PSEUDOSECTION:
; EDNS: version: 0, flags: do; udp: 1232
; NSID: 67 72 6f 6f 74 2d 70 61 63 32 2d 32 ("groot-pac2-2")
; COOKIE: ef550b6937d4b451010000006b1293af40248456f04c2cd3 (good)
;; AUTHORITY SECTION:
com.			172800	IN	NS	d.gtld-servers.net.
com.			172800	IN	NS	l.gtld-servers.net.
com.			172800	IN	NS	m.gtld-servers.net.
com.			172800	IN	NS	h.gtld-servers.net.
com.			172800	IN	NS	b.gtld-servers.net.
com.			172800	IN	NS	a.gtld-servers.net.
com.			172800	IN	NS	f.gtld-servers.net.
com.			172800	IN	NS	e.gtld-servers.net.
com.			172800	IN	NS	c.gtld-servers.net.
com.			172800	IN	NS	g.gtld-servers.net.
com.			172800	IN	NS	j.gtld-servers.net.
com.			172800	IN	NS	k.gtld-servers.net.
com.			172800	IN	NS	i.gtld-servers.net.
com.			86400	IN	DS	19718 13 2 8ACBB0CD28F41250A80A491389424D341522D946B0DA0C0291F2D3D771D7805A
com.			86400	IN	RRSIG	DS 8 1 86400 20261217050000 20261204040000 8763 . Y5gjoZCnEm7//melIBY63UraxdehsHboG0zd9BiCygAkqWWIQ+uGwWiTOsaL+hN8RX3ZNxEdRO2yePP0mDT8dpEyAsA2CF/UTr0gXkDay8r4YP4FwsZJciEK+hNjENqVLnOoqzt3k0Wp7FeC0Oii7m0MO1lFoTJ2Pk/ory0vE0RxQw9ZPC07omLW1YMl9fuV0ymCVIWIH4FihSbmXJpWodZHF9FbkfFz8HIVDbpP4yB1da5xC/IDlWx/BqYFT7ZPNxFX5woxQHmUDUd9Y5T1SXeH9Ctnv7pWgVJ/Z6jrD8v8Z2CbhIj+x95ZwP5glGP4vNdHgvj8krV6vFltxpCf3g==

;; Received 1216 bytes from 192.112.36.4#53(g.root-servers.net) in 3 ms

;; Got answer:
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 41871
;; flags: qr; QUERY: 1, ANSWER: 0, AUTHORITY: 6, ADDITIONAL: 13

;; OPT PSEUDOSECTION:
; EDNS: version: 0, flags: do; udp: 4096
; NSID: 6e 6e 6e 31 2d 70 61 6f 33 ("nnn1-pao3")
;; AUTHORITY SECTION:
jsdelivr.com.		172800	IN	NS	saanvi.ns.cloudflare.com.
jsdelivr.com.		172800	IN	NS	pedro.ns.cloudflare.com.
CK0POJMG874LJREF7EFN8430QVIT8BSM.com. 900 IN NSEC3 1 1 0 - CK0Q35HRS4H76G6CHNB9414CJN6S5UPL NS SOA RRSIG DNSKEY NSEC3PARAM
CK0POJMG874LJREF7EFN8430QVIT8BSM.com. 900 IN RRSIG NSEC3 13 2 900 20261208002637 20261130231637 65344 com. KlQoD6WWSR3sPkSTMVAY09gYZGpAHzGexYIYilmaC4s/Ne8g5yOJ6j5uJ7rjJGGojraHZyMl8Yeh2m56FLNVzw==
DFVRO6RKG6IE2A8NKI1T723I5E9OPK5Q.com. 900 IN NSEC3 1 1 0 - DFVRPM4IRCJVRNJ32DF0057VVOM3N5JS NS DS RRSIG
DFVRO6RKG6IE2A8NKI1T723I5E9OPK5Q.com. 900 IN RRSIG NSEC3 13 2 900 20261208034133 20261201023133 65344 com. LRdFOMHkYReGMTA6jZ/pyy+bmm1xhYSsGO/5sSIVl3uPSb71Y0DfbnVRgxNp17t7Mf13lXN8ftrlqUa2tl5zbg==

;; Received 730 bytes from 192.41.162.30#53(l.gtld-servers.net) in 101 ms

;; Got answer:
;; ->>HEADER<<- opcode: QUERY, status: NOERROR, id: 59307
;; flags: qr aa; QUERY: 1, ANSWER: 2, AUTHORITY: 0, ADDITIONAL: 1

;; OPT PSEUDOSECTION:
; EDNS: version: 0, flags: do; udp: 1232
; NSID: 31 31 37 34 6d 35 37 ("1174m57")
;; ANSWER SECTION:
jsdelivr.com.		300	IN	A	104.21.8.91
jsdelivr.com.		300	IN	A	172.67.130.104

;; Received 84 bytes from 162.159.44.183#53(pedro.ns.cloudflare.com) in 2 ms
```

You can also view the results at https://globalping.io/?measurement=231IJgO1ZKLa99HhP00021cfj
