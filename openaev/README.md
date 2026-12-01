# OpenAEV local (Docker) - animation de l'exercice pulse-check

Version allegee de la pile officielle OpenAEV (<https://github.com/OpenAEV-Platform/docker>), pour
construire et tester la chronologie de l'exercice sur un PC, hors du Proxmox du projet (pas de memoire
disponible la-bas).

| Service | Role | Acces |
|---|---|---|
| openaev | Plateforme : scenarios, injects, chronologie, attendus | <http://localhost:8080> |
| mailpit | Fausse boite mail : recoit les injects e-mail, rien ne part sur internet | <http://localhost:8025> |
| pgsql, minio, rabbitmq, elasticsearch | Dependances d'OpenAEV (Elasticsearch borne a 1 Go) | internes |
| collector-mitre-attack | Importe les techniques ATT&CK pour les rattacher aux injects | interne |

Retires par rapport a l'officiel : XTM One, injecteurs Nmap/Nuclei (scanners reseau), collecteurs
Atomic Red Team et NVD. Les ports ne sont publies que sur `127.0.0.1`.

**Memoire** : environ 4 Go. Fermer les applications lourdes avant de demarrer (le PC a 15,6 Go).

## Demarrage

1. Lancer **Docker Desktop** et attendre « Engine running ».
2. Dans ce dossier :
   ```bash
   docker compose up -d
   docker compose ps
   ```
   Premier demarrage : 5 a 10 minutes (telechargement des images, initialisation de la base).
3. Ouvrir <http://localhost:8080>. Compte : `OPENAEV_ADMIN_EMAIL` / `OPENAEV_ADMIN_PASSWORD` du fichier
   `.env` (genere localement avec des secrets aleatoires, ignore par git ; `.env.example` liste les cles).

Arret : `docker compose stop` (les donnees sont conservees). Remise a zero : `docker compose down -v`.

## Mini-scenario de test (injects de communication uniquement)

But : verifier la chaine scenario -> injects -> reception par les joueurs, sans toucher au jumeau.

1. **Equipes** : creer `SOC` (joueurs fictifs `analyste1@ch-saintpouls.example.com`, `analyste2@ch-saintpouls.example.com`) et
   `Direction-DPO` (`direction@` et `dpo@ch-saintpouls.example.com`), plus `Soignants` (`c.morel@ch-saintpouls.example.com`).
2. **Scenario** « P13-H - mini » avec les injects ci-dessous (type *Send individual mails*) :

| Delai | Destinataires | Inject |
|---|---|---|
| T+0 | Soignants | Courriel simule « mise a jour obligatoire du DPI » (leurre de l'exercice) |
| T+10 | SOC | Alerte : flux sortant inhabituel depuis PC-INF-01 |
| T+30 | SOC | Alerte : session SSO de c.morel vue depuis une nouvelle adresse |
| T+50 | SOC | Alerte : volume anormal de consultations dans le DPI |
| T+75 | Direction-DPO | Annonce de revente de donnees sur un forum : decision de crise attendue |

3. Rattacher chaque inject a sa technique ATT&CK (vol de cookie de session web, reutilisation de
   session web, etc.) et definir un **attendu** (ex. « le SOC signale l'incident »).
4. Lancer une **simulation** en acceleré, lire les e-mails dans Mailpit, valider les attendus dans
   OpenAEV, puis consulter le bilan (taux de detection, delais de reaction).

Les injects techniques (agent OpenAEV sur une machine du jumeau) viendront ensuite, quand OpenAEV
sera joignable depuis la Cyberfarm.

> Les adresses en `.local` sont refusees par OpenAEV (e-mail invalide) : utiliser le domaine
> reserve `ch-saintpouls.example.com` pour les joueurs fictifs.

## Creation automatique du mini-scenario

`node creer-scenario-p13h.mjs` cree, via l'API d'OpenAEV (jeton admin du `.env`) : les equipes
`Soignants`, `SOC` et `Direction-DPO` (5 joueurs fictifs), le scenario « P13-H - mini (test) » et ses
5 injects e-mail espaces d'une minute, chacun avec un attendu manuel. Relancable sans doublon.
Lancer ensuite la simulation depuis l'interface (Scenarios -> Lancer) et suivre les e-mails dans Mailpit.

## Tunnel vers le jumeau (injects techniques)

Pour que les agents OpenAEV des machines du jumeau joignent l'OpenAEV de ce PC :

1. Etre sur le **reseau de l'INSA** (Wi-Fi ou cable du campus) ; le VPN de l'ecole convient aussi.
2. `bash tunnel-openaev.sh` (laisser tourner ; le PC doit rester allume et connecte).
3. Les agents utilisent `http://10.0.10.254:8080` (parametre `OPENAEV_AGENT-URL` du compose).

Mise en place (deja faite le 01/12/2026) :
- page NAT du portail du projet : `WAN 2222 -> gw-routeur 10.0.0.205:22` ;
- cle `~/.ssh/pulse_tunnel_openaev` du PC ajoutee a `/home/user/.ssh/authorized_keys` de gw-routeur avec
  `restrict,port-forwarding,permitlisten="10.0.10.254:8080"` : elle ne permet que ce tunnel ;
- `GatewayPorts clientspecified` dans `/etc/ssh/sshd_config.d/90-tunnel-openaev.conf` sur gw-routeur.

Verifie depuis gw-routeur : `10.0.10.254:8080` en ecoute, reponse `HTTP/1.1 200` d'OpenAEV.

## Agent OpenAEV sur pc-inf-01 (installe le 01/12/2026)

Agent Windows en service (compte SYSTEM), visible dans OpenAEV -> Assets -> Endpoints (`pc-inf-01`).
Il ne fonctionne que si le tunnel 8080 tourne sur le PC.

Methode utilisee (la console noVNC ne transmet ni Maj ni AltGr, donc pas d'URL tapable) :
1. Script d'installation genere par OpenAEV (Agents -> Windows -> service), servi temporairement
   depuis le PC sur `127.0.0.1:8081`, publie sur gw-routeur par un 2e tunnel `-R 10.0.10.254:8081:...`.
2. Sur gw-routeur, regle temporaire `table ip amorce` :
   `ip saddr 10.0.10.21 ip daddr 10.0.10.254 tcp dport 80 dnat to 10.0.10.254:8081`.
   **Utiliser `dnat to`, pas `redirect`** : eth2 porte aussi une adresse 169.254.x en premier et
   `redirect` y envoie le trafic (connexion refusee).
3. Dans un PowerShell administrateur de pc-inf-01, l'adresse du serveur DNS (= 10.0.10.254) sert d'URL :
   `$g = select -inp (get-dnsclientserveraddress -interfacealias e* -addressfamily (($true -as 'int') -shl ($true -as 'int'))) -exp serveraddresses`
   puis `iex (irm $g)`.
Test de bout en bout : `node tester-agent.mjs` (commande inoffensive : nom de machine, compte, heure).
Resultat du 01/12/2026 : statut EXECUTED en ~40 s, sortie `pc-inf-01` / `autorite nt\systeme`, code 0.

4. Nettoyage fait : table `amorce` supprimee, serveur et tunnel 8081 arretes, cle SSH du tunnel
   de nouveau limitee a `permitlisten="10.0.10.254:8080"`.
