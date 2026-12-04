# E-commerce demo: Flask, MySQL e Kubernetes

Demo didattica composta da un frontend clienti Flask, un'applicazione Flask di backoffice separata, un backend Flask con API JSON e MySQL. Le due interfacce inoltrano le richieste al backend; in Kubernetes le API sono anche raggiungibili direttamente tramite il reverse proxy NGINX. Soltanto il backend accede a MySQL.

> Non è un sistema pronto per la produzione. Usa il server di sviluppo Flask, credenziali demo configurate localmente, uno storage locale non replicato e un setup Kubernetes essenziale. Non esporre questo ambiente a Internet.

## Architettura e funzionalità

- **Frontend**: pagine catalogo, registrazione, login e ordini; sessione firmata, cookie HttpOnly/SameSite=Lax e protezione CSRF dei form.
- **Backoffice**: accesso riservato agli amministratori; creazione, modifica, attivazione e disattivazione degli articoli; consultazione di utenti e ordini. Ha una sessione e una chiave di firma separate e protezione CSRF dei form.
- **Backend**: API JSON con JWT Bearer, password hashate con Werkzeug e autorizzazione amministratore per gestire il catalogo.
- **MySQL**: utenti, articoli, ordini e righe d'ordine. Prezzo e totale sono calcolati lato backend; lo stock è aggiornato nella transazione di creazione ordine.
- **API**: `POST /api/auth/register`, `POST /api/auth/login`, `GET /api/items`, `POST/PATCH /api/items` (admin), `POST /api/orders`, `GET /api/orders` (solo ordini dell'utente autenticato).
- **API amministrative**: `GET /api/admin/me`, `/api/admin/items`, `/api/admin/items/{id}`, `/api/admin/users` e `/api/admin/orders`, riservate agli amministratori. Il catalogo amministrativo include gli articoli inattivi.

I payload principali sono:

```json
{"email":"buyer@example.test","password":"at-least-12-characters"}
{"items":[{"item_id":1,"quantity":2}]}
{"name":"Notebook","description":"Demo","price":"24.90","stock":20}
```

Le API restituiscono JSON e codici HTTP standard (`201` per creazioni, `400` per input non valido, `401` per autenticazione mancante/non valida, `403` per ruolo insufficiente, `404` per risorsa non trovata, `409` per conflitti come email duplicata o stock insufficiente). Gli endpoint di salute del backend sono `/health/live` e `/health/ready`.

## Struttura

```text
backend/app/             API, modelli e comando CLI
frontend/app/            UI Flask, template e form
backoffice/app/          UI amministrativa Flask separata
database/init/           Schema e dati demo eseguiti al primo avvio MySQL
tests/                   Test automatizzati
kind/cluster.yaml        Cluster kind a 4 nodi (1 control-plane + 3 worker)
k8s/                     Manifest Kubernetes
policies/                Policy Kyverno usata dall'audit locale
monitoring/              Deployment e configurazione Prometheus, Grafana ed exporter
ethical-hacking/         Manuale e simulazioni autorizzate non distruttive
reports/kubernetes-audit/ Copia dei report storici dell'audit Kubernetes
scripts/                 Build, deploy, rimozione e analisi di sicurezza PowerShell
docker-compose.yml       Stack locale
docker-compose.proxy.yml NGINX Docker sulla rete kind per l'accesso al cluster
nginx/default.conf       Reverse proxy verso i NodePort frontend, backend e backoffice
requirements-app.txt     Dipendenze runtime fissate
requirements-dev.txt     Dipendenze per i test
matrice-cis-kubernetes.md Matrice di copertura e limiti CIS Kubernetes
prompting-base.md        Prompt iniziale
prompting-base-migliorato.md Prompt migliorato usato per il progetto
```

Gli script PowerShell disponibili sono:

| Script | Funzione |
|---|---|
| `scripts\build-images.ps1` | Build locale delle tre immagini applicative con tag `:dev`. |
| `scripts\scan-image.ps1` | Scansione di una singola immagine Docker locale. |
| `scripts\scan-images.ps1` | Scansione delle quattro immagini del progetto e dei file di configurazione. |
| `scripts\install-kubernetes-audit-tools.ps1` | Installazione locale degli strumenti mancanti per l'audit Kubernetes. |
| `scripts\audit-kubernetes.ps1` | Audit Kubernetes con report; non applica correzioni. |
| `scripts\deploy-kubernetes.ps1` | Deploy dei componenti Kubernetes nel context indicato. |
| `scripts\undeploy-kubernetes.ps1` | Rimozione delle risorse applicative nominate, preservando PVC e Secret. |
| `scripts\destroy-kubernetes.ps1` | Eliminazione dell'intero namespace, previa conferma esplicita. |

Per il laboratorio di sicurezza e le simulazioni su ambiente autorizzato, consulta il [manuale di ethical hacking](ethical-hacking/manuale.md).

## Prerequisiti

- Docker Desktop avviato con risorse sufficienti; Docker Compose v2 (`docker compose`).
- Python 3.12 e `pip` per i test locali.
- Per Kubernetes: `kind`, `kubectl`, un cluster Docker Desktop compatibile con kind e accesso Internet per scaricare immagini e componenti.
- PowerShell su Windows. I comandi qui sotto sono per PowerShell, salvo diversa indicazione.

Verifica gli strumenti:

```powershell
docker version
docker compose version
python --version
kind version
kubectl version --client
```

## Avvio locale con Docker Compose

Crea la configurazione locale e genera credenziali casuali. Conserva `.env` solo in locale: è escluso da Git.

```powershell
Copy-Item .env.example .env
$rootPassword = python -c "import secrets; print(secrets.token_urlsafe(32))"
$dbPassword = python -c "import secrets; print(secrets.token_urlsafe(32))"
$jwtSecret = python -c "import secrets; print(secrets.token_urlsafe(48))"
$frontendSecret = python -c "import secrets; print(secrets.token_urlsafe(32))"
$backofficeSecret = python -c "import secrets; print(secrets.token_urlsafe(32))"
```

Apri `.env` e assegna i valori generati a `MYSQL_ROOT_PASSWORD`, `MYSQL_PASSWORD`, `BACKEND_JWT_SECRET`, `FRONTEND_SECRET_KEY` e `BACKOFFICE_SECRET_KEY`. Anche un `.env` già esistente va aggiornato con la nuova chiave distinta. Il file di esempio lascia intenzionalmente vuoti i segreti; Compose si rifiuta di avviare i servizi se i valori obbligatori mancano.

```powershell
docker compose config
docker compose up --build -d
docker compose ps
docker compose logs --follow frontend backoffice backend mysql
```

Apri `http://localhost:5000`. Registra un account, effettua l'accesso e prova a creare un ordine. Lo schema e tre articoli demo vengono caricati solo alla prima inizializzazione del volume MySQL.

Per creare l'utente amministratore, esegui il comando interattivo; inserisci la password al prompt, senza passarla come argomento:

```powershell
docker compose exec backend flask --app app:create_app create-admin --email admin@example.test
```

Accedi con questo account a `http://localhost:5001/admin/`. Utenti e ordini sono in sola lettura; gli articoli si possono creare, modificare e attivare/disattivare. Un utente non amministratore non può accedere.

L'API backend è raggiungibile solo da localhost sulla porta 8000. Per aggiungere un articolo con l'account admin:

```powershell
$loginBody = @{ email = "admin@example.test"; password = "<inserisci-la-password-admin>" } | ConvertTo-Json
$token = (Invoke-RestMethod -Method Post -Uri http://localhost:8000/api/auth/login -ContentType "application/json" -Body $loginBody).access_token
$itemBody = @{ name = "New demo item"; description = "Created by an admin"; price = "12.50"; stock = 5 } | ConvertTo-Json
Invoke-RestMethod -Method Post -Uri http://localhost:8000/api/items -ContentType "application/json" -Headers @{ Authorization = "Bearer $token" } -Body $itemBody
```

`PATCH /api/items/{id}` modifica un articolo, inclusa la possibilità di disattivarlo con `{"is_active":false}`.

Per fermare i container preservando i dati:

```powershell
docker compose down
```

Per eliminare anche il database demo (operazione distruttiva):

```powershell
docker compose down --volumes
```

## Test e verifiche container

Installa le dipendenze in un virtual environment ed esegui i test:

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\Activate.ps1
python -m pip install --requirement requirements-dev.txt
python -m pytest -q
```

Gli script PowerShell automatizzano le analisi di sicurezza:

- **Trivy** e **Grype**: vulnerabilità delle immagini; Trivy verifica anche vulnerabilità, segreti e configurazioni nei file del progetto.
- **Hadolint**: Dockerfile applicativi; **Checkov**: manifest Kubernetes e Dockerfile.
- **Dockle**: controlli di sicurezza delle immagini; **Syft**: SBOM CycloneDX per ciascuna immagine.

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\scan-image.ps1 -Image nginx:stable-alpine
```

`scan-image.ps1` analizza una qualsiasi immagine Docker locale specificata con `-Image`, senza ricostruirla. Esegue Trivy, Grype, Dockle e Syft sull'immagine; non analizza Dockerfile o manifest.

Per analizzare le quattro immagini backend, frontend, backoffice e MySQL:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\scan-images.ps1 -SkipBuild
```

`scan-images.ps1` richiama `scan-image.ps1` una volta per ciascuna delle quattro immagini e analizza una volta i file del progetto con Trivy e Checkov; Hadolint analizza tutti e tre i Dockerfile applicativi. Con `-SkipBuild` usa le immagini già presenti; ometti l'opzione per ricostruire backend, frontend e backoffice. I report delle altre immagini non vengono cancellati.

Le quattro immagini previste sono `ecommerce-backend:dev`, `ecommerce-frontend:dev`, `ecommerce-backoffice:dev` e `mysql:8.4.4`. Entrambi gli script accettano `-Severity` e `-ReportDirectory`; il percorso dei report può essere assoluto o relativo alla radice del progetto. Ad esempio:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\scan-image.ps1 -Image ecommerce-backoffice:dev -Severity CRITICAL -ReportDirectory .trivy-reports
```

Sono necessari Docker Desktop e tutti e sei gli strumenti installati nel `PATH`. In questa macchina sono disponibili anche in `%LOCALAPPDATA%\EcommerceScanTools\bin`, aggiunto al PATH utente; apri un nuovo terminale per usare i comandi direttamente. Lo script include automaticamente questa cartella nel PATH del proprio processo. Grype e Trivy possono scaricare database di vulnerabilità; Checkov viene eseguito senza download di policy né upload dei risultati.

L'opzione `-ExecutionPolicy Bypass` vale solo per il processo avviato e non modifica la policy persistente. Le immagini selezionate devono essere presenti localmente. I report JSON vengono salvati in `.trivy-reports/`, esclusa da Git, con un nome derivato dall'immagine e un hash per distinguerli: possono contenere dati sensibili, quindi proteggili e non condividerli indiscriminatamente. Una nuova scansione sostituisce i report delle stesse immagini e dei controlli sul progetto nella directory scelta; usa una directory diversa per conservarne lo storico. Dockle analizza una copia temporanea locale dell'immagine, eliminata dopo ogni scansione.

Lo script restituisce un codice diverso da zero se una scansione fallisce o rileva problemi: Trivy usa HIGH/CRITICAL per default, Grype segnala dalla severità più bassa selezionata in su, Dockle da WARN in su, Hadolint e Checkov usano le proprie soglie predefinite. Per cambiare la soglia di Trivy e Grype usa, ad esempio, `-Severity CRITICAL`. Syft genera un inventario, non valuta vulnerabilità.

Le scansioni possono segnalare vulnerabilità nelle immagini base o nelle dipendenze. Valuta i report, aggiorna versioni verificate e ripeti la scansione; non ignorare risultati senza documentare la motivazione. Lo script automatizza l'analisi, ma non applica modifiche di hardening alle immagini.

### Audit di hardening Kubernetes

La [matrice CIS Kubernetes](matrice-cis-kubernetes.md) documenta copertura, evidenze storiche e controlli da verificare; non costituisce un'attestazione di conformità.

Per analizzare il namespace `ecommerce`, i manifest locali e, dove necessario, nodi e RBAC del cluster:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\audit-kubernetes.ps1 -Context docker-desktop
```

Il context è obbligatorio. Servono Windows AMD64, Docker Desktop avviato, `kubectl`, un cluster kind locale e permessi di lettura Kubernetes sufficienti anche per nodi e RBAC cluster-wide. Docker deve poter eseguire comandi nei container dei nodi. Lo script richiama automaticamente `scripts\install-kubernetes-audit-tools.ps1` se mancano strumenti; l'installer scarica da GitHub versioni fissate e verifica SHA-256, ma riutilizza eventuali eseguibili già presenti nel PATH. Sono necessari `curl.exe`, `tar.exe` e accesso Internet per installare gli strumenti mancanti.

L'installer può anche essere eseguito separatamente:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\install-kubernetes-audit-tools.ps1
```

Le versioni previste dall'installer sono Kubescape 4.0.21, kube-bench 0.17.0, KubeLinter 0.8.3, Polaris 10.2.7, kube-score 1.20.0, Kyverno CLI 1.20.0, kubeaudit 0.22.2 e rbac-tool 1.20.0. Gli eseguibili Windows installati sono in `%LOCALAPPDATA%\EcommerceKubeAudit\bin`; kube-bench è una distribuzione Linux in `%LOCALAPPDATA%\EcommerceKubeAudit\kube-bench`. Le versioni degli strumenti già presenti e riutilizzati possono essere diverse.

L'audit non applica manifest, policy o modifiche alle risorse Kubernetes e non effettua remediation. Kyverno è usato esclusivamente come CLI locale, senza installare controller nel cluster. Per kube-bench vengono temporaneamente copiati binario e configurazione in una directory privata e univoca sotto `/var/tmp` di ciascun container nodo; lo script la rimuove anche in caso di errore. Prima di scrivere nei nodi confronta `providerID`, etichette Docker, UID del namespace e UID del nodo con l'API del control plane kind locale. Se non riesce a verificare la corrispondenza, non esegue il controllo su quel nodo.

| Strumento | Perimetro e soglia |
|---|---|
| Kubescape | Manifest in `k8s`; segnala HIGH/CRITICAL e severità sconosciuta. Usa `--keep-local`, disabilita host scan e controlli di firma delle immagini; non è una scansione di vulnerabilità delle immagini. |
| KubeLinter | Manifest in `k8s`; rileva i problemi secondo i controlli predefiniti. |
| Polaris | Manifest locali in `k8s`; codice di rilievo per risultati `danger`. La modalità live non viene usata perché, nel cluster verificato, `--namespace` ha comunque incluso risorse di altri namespace. |
| kube-score | Manifest dei quattro workload; include warning e usa la versione Kubernetes del server. |
| Kyverno | Policy CEL locale `policies\audit-workloads.yaml` sui manifest dei workload: `runAsNonRoot` richiesto a livello Pod senza override `false`, `allowPrivilegeEscalation: false` su container e init container, e `automountServiceAccountToken: false` esplicito sul Pod. Le valutazioni si fermano al primo controllo non superato per risorsa; rieseguire dopo le correzioni. |
| kubeaudit | Risorse live nel namespace `ecommerce`; segnala anche gli avvisi presenti nel report. Il progetto è deprecato upstream. |
| rbac-tool | **Intero cluster**, incluse identità e autorizzazioni di altri namespace; i risultati possono contenere dati sensibili. |
| kube-bench | Controlli CIS di nodi, control plane ed etcd; i warning richiedono verifica manuale. Il target `policies` non viene eseguito. |

kube-bench usa **CIS 2.0**: la versione distribuita 0.17.0 lo associa ufficialmente a Kubernetes 1.34 e 1.35, non a 1.36. Per altre versioni, inclusa quella del cluster verificato, i risultati sono soltanto indicativi e non attestano conformità. I controlli dentro i container kind non equivalgono a una verifica completa dell'host. Anche gli altri strumenti hanno perimetri e controlli diversi: l'assenza di rilievi a una soglia non dimostra che l'ambiente sia sicuro.

Ogni esecuzione crea una directory distinta sotto `%LOCALAPPDATA%\EcommerceKubeAudit\reports`, con ACL Windows limitata all'utente corrente. Contiene report JSON separati, log diagnostici e `summary.json`; kubeaudit produce JSON Lines. Proteggere e conservare questi file secondo le proprie procedure: possono includere informazioni sul cluster, anche di altri namespace. Kubescape non carica i risultati (`--keep-local`); la telemetria OTLP tramite `OTEL_EXPORTER_OTLP_ENDPOINT` viene disabilitata per il processo e ripristinata al termine. I tool possono comunque scaricare i propri controlli e aggiornamenti.

Il riepilogo distingue `findings`, `error` e `ok` alla soglia del singolo strumento; `incomplete` indica le limitazioni dell'audit. Codice di uscita **2**: errore operativo; **1**: rilievi o copertura incompleta; **0**: nessun rilievo e copertura completa. Con i limiti descritti sopra la copertura è sempre dichiarata incompleta, anche senza rilievi. Per i test locali:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\test_audit_kubernetes.ps1
```

Il test usa mock per l'orchestrazione e la CLI Kyverno locale per provare le policy; non richiede modifiche al cluster. I test degli script di deploy e rimozione usano `kubectl` simulato e possono essere avviati con:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\test_deploy_kubernetes.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\test_undeploy_kubernetes.ps1
```

#### Risultato dell'audit del 3 dicembre 2026

L'esecuzione sul context `docker-desktop`, namespace `ecommerce`, ha prodotto un [riepilogo storico](reports/kubernetes-audit/20261203-221046-a5451099557a43b6aad2dbd56112e2d3/summary.json), copiato nel progetto insieme agli altri report e log dell'esecuzione. È una **fotografia storica**, non una verifica dello stato corrente. I percorsi assoluti nel riepilogo restano quelli originali; i file corrispondenti sono nella stessa cartella della copia.

- Kubescape, KubeLinter, kube-score, Kyverno, kubeaudit e rbac-tool hanno segnalato rilievi; rbac-tool ne ha riportati 17 a livello cluster.
- KubeLinter ha segnalato il filesystem root scrivibile del container MySQL; Kyverno ha segnalato su tutti e quattro i workload l'assenza di `automountServiceAccountToken: false` esplicito nei manifest analizzati.
- Polaris non ha segnalato risultati alla soglia `danger`; il report può comunque contenere risultati sotto tale soglia.
- kube-bench ha rilevato 12 controlli non superati e 22 controlli manuali/avvisi sul control plane; su ciascuno dei tre worker, 2 non superati e 6 manuali/avvisi. Kubernetes 1.36.1 non era mappato dalla versione kube-bench utilizzata, quindi questi risultati sono indicativi.
- Lo script è uscito con codice 1 per rilievi e copertura incompleta. Nessuna correzione è stata applicata automaticamente: esamina i report prima di decidere gli interventi e ripeti l'audit dopo ogni modifica.

## Deployment su Kubernetes

### Cluster e componenti aggiuntivi

L'ambiente di destinazione è un cluster kind a quattro nodi ospitato nei container di Docker Desktop su Windows 11. In questa configurazione il context `kubectl` attivo si chiama `docker-desktop`: il nome del context non implica che si tratti di un cluster diverso da kind. Verificalo prima di applicare i manifest:

```powershell
kubectl config current-context
kubectl get nodes -o wide
kubectl get storageclass -o wide
```

Il PVC MySQL usa lo StorageClass locale `standard` (provisioner `rancher.io/local-path`) disponibile nel cluster verificato. Se usi un cluster diverso, modifica `storageClassName` in `k8s/03-storage.yaml` in base al provisioner installato. Lo storage resta locale al nodo e non è replicato.

Il file `kind/cluster.yaml` è un template per creare un nuovo cluster kind con un control-plane e tre worker; non occorre eseguirlo se vuoi usare il cluster già attivo:

```powershell
kind create cluster --name ecommerce-demo --config kind/cluster.yaml
kubectl config use-context kind-ecommerce-demo
kubectl get nodes -o wide
```

Per il cluster Docker Desktop kind già attivo, `docker-compose.proxy.yml` avvia NGINX come container Docker collegato alla rete bridge `kind`. La porta host è limitata a `127.0.0.1:8080`, evitando conflitti con IIS o altri servizi sulla porta 80. I percorsi sono:

- `/api/` → `desktop-control-plane:30081` → Service backend `8000` → API Flask. Il prefisso `/api/` è mantenuto.
- `/admin/` → `desktop-control-plane:30082` → Service backoffice `5001` → UI amministrativa. Il prefisso `/admin/` è mantenuto; `/admin` viene reindirizzato a `/admin/`.
- `/` e gli altri percorsi → `desktop-control-plane:30080` → Service frontend `5000` → pagine Flask.

Frontend e backoffice chiamano il backend internamente tramite `http://backend:8000`. Apri il backoffice su `http://localhost:8080/admin/` dopo aver creato un amministratore. Le API protette mantengono l'autenticazione JWT e i controlli di autorizzazione anche attraverso il proxy. MySQL non è esposto dal proxy.

```powershell
docker compose -f docker-compose.proxy.yml up -d
Invoke-WebRequest http://localhost:8080/
Invoke-RestMethod http://localhost:8080/api/items
```

Se modifichi `nginx/default.conf` con il container già avviato, verifica e ricarica la configurazione:

```powershell
docker compose -f docker-compose.proxy.yml exec -T nginx nginx -t
docker compose -f docker-compose.proxy.yml exec -T nginx nginx -s reload
```

Arresta solo il reverse proxy, senza toccare il cluster o i suoi dati:

```powershell
docker compose -f docker-compose.proxy.yml down
```

I NodePort sono disponibili anche agli altri container che raggiungono i nodi sulla rete `kind`, senza passare per NGINX; il bind su loopback limita solo la porta host pubblicata dal proxy. Le regole NetworkPolicy per `172.18.0.0/16` corrispondono alla rete `kind` verificata in questo ambiente e valgono soltanto se applicate dal CNI. Se la subnet differisce, ricavala con `docker network inspect kind` e aggiorna le regole in `k8s/07-network-policy.yaml`. La porta `8080` non è esposta in LAN o su Internet.

Le policy isolano in ingresso e in uscita tutti i Pod del namespace e consentono solo i seguenti flussi:

| Pod | Ingresso consentito | Uscita consentita |
| --- | --- | --- |
| frontend | rete `kind` o controller Ingress → TCP 5000 | backend TCP 8000; DNS TCP/UDP 53 |
| backoffice | rete `kind` o controller Ingress → TCP 5001 | backend TCP 8000; DNS TCP/UDP 53 |
| backend | frontend, backoffice, rete `kind` o controller Ingress → TCP 8000 | MySQL TCP 3306; DNS TCP/UDP 53 |
| MySQL | backend → TCP 3306 | nessuna regola di uscita aggiuntiva |

Il DNS consentito è quello dei Pod `k8s-app: kube-dns` nel namespace `kube-system`; adatta i selettori se il cluster usa un DNS diverso. La subnet `kind` non identifica esclusivamente il container NGINX: autorizza anche altre sorgenti di quella rete sulle porte indicate e può includere indirizzi dei nodi dopo NAT. L'indirizzo sorgente osservato per NodePort e Service dipende da CNI e NAT: verifica i flussi sul cluster effettivo. Il traffico di risposta alle connessioni consentite è consentito dalle NetworkPolicy stateful; non considerare le policy un blocco del traffico locale o delle comunicazioni con il nodo che ospita il Pod. MySQL nel cluster verificato usa `skip_name_resolve`; se la configurazione richiede risoluzione DNS dal server, aggiungi un'egress DNS mirata anche per MySQL.

`k8s/06-ingress.yaml` è un Ingress Kubernetes opzionale per cluster in cui sia effettivamente installato un controller con classe `ngnix`; non avvia né configura da solo un controller. Per l'host `ecommerce.local`, instrada `/api` al backend sulla porta Service `8000`, `/admin` al backoffice sulla porta `5001` e gli altri percorsi al frontend sulla porta `5000`, senza riscrivere i prefissi. La NetworkPolicy permette l'accesso dai Pod con etichetta `app.kubernetes.io/name: ingress-nginx` nel namespace `ingress-nginx`: se il controller usa altri namespace o etichette, adegua i selettori. In questa configurazione il reverse proxy Docker è il punto d'ingresso, quindi il manifest Ingress non è necessario.

### Deployment automatico

Con le immagini `ecommerce-backend:dev`, `ecommerce-frontend:dev` e `ecommerce-backoffice:dev` già disponibili ai nodi del cluster, esegui:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\deploy-kubernetes.ps1 -Context docker-desktop
```

Il context è obbligatorio ed è passato a ogni comando `kubectl`. Lo script applica namespace, quota, ConfigMap, storage, MySQL, applicazioni e NetworkPolicy, quindi attende i rollout. Dopo aver applicato le nuove policy rimuove le quattro policy obsolete `ecommerce-traffic`, `backend-db-egress`, `backoffice-ingress` e `backend-proxy-ingress`: le NetworkPolicy sono additive e, se rimanessero, allargherebbero ancora gli accessi. Riutilizza `ecommerce-secrets`; solo se il Secret e la PVC MySQL non esistono ne genera uno nuovo. Se la PVC esiste ma manca il Secret, si interrompe: ripristina le credenziali originali, senza generare password incompatibili con i dati già presenti. Crea se necessario e altrimenti riutilizza il Secret separato `backoffice-secrets`, che contiene la chiave di firma delle sessioni amministrative.

Lo script **non** costruisce o importa immagini, né avvia il proxy Docker o applica Ingress e HPA. Con `imagePullPolicy: IfNotPresent`, ricostruire lo stesso tag non aggiorna automaticamente i Pod già avviati: distribuisci immagini con tag nuovi e adegua i manifest per un aggiornamento affidabile. Per preparare le immagini o eseguire il deploy manualmente, segui la procedura successiva.

### Build immagini e manifest manuali

Per costruire localmente le tre immagini applicative con i tag usati dai manifest:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-images.ps1
```

Lo script usa la radice del progetto come contesto anche se avviato da un'altra directory. Non costruisce MySQL, non carica immagini in kind e non modifica il deployment. In alternativa, dalla radice del progetto:

```powershell
docker build -f backend/Dockerfile -t ecommerce-backend:dev .
docker build -f frontend/Dockerfile -t ecommerce-frontend:dev .
docker build -f backoffice/Dockerfile -t ecommerce-backoffice:dev .
kubectl apply -f k8s/00-namespace.yaml
```

Le immagini devono essere disponibili nel runtime di ogni nodo su cui possono essere schedulati i Pod. Per un cluster kind, importa le immagini indicando il nome effettivo del cluster:

```powershell
kind load docker-image ecommerce-backend:dev --name ecommerce-demo
kind load docker-image ecommerce-frontend:dev --name ecommerce-demo
kind load docker-image ecommerce-backoffice:dev --name ecommerce-demo
```

Nel cluster Docker Desktop di questo laboratorio, i nodi kind usano il registry mirror di Docker Desktop: dopo la build, si possono caricare le immagini in ciascun nodo con `docker exec <nome-nodo> crictl pull docker.io/library/<immagine>:dev`. Questa procedura dipende dal mirror configurato e non è generale per tutti i cluster kind. Verifica gli ID immagine nei nodi; dopo aver aggiornato un tag già presente, un nuovo Pod è necessario per usare l'immagine aggiornata.

Su una nuova installazione, imposta i segreti senza salvarli in un file versionato; usa valori casuali e distinti. Se esiste già la PVC MySQL, preserva il Secret esistente e non rigenerare le credenziali:

```powershell
$rootPassword = python -c "import secrets; print(secrets.token_urlsafe(32))"
$dbPassword = python -c "import secrets; print(secrets.token_urlsafe(32))"
$jwtSecret = python -c "import secrets; print(secrets.token_urlsafe(48))"
$frontendSecret = python -c "import secrets; print(secrets.token_urlsafe(32))"
kubectl create secret generic ecommerce-secrets -n ecommerce `
  --from-literal=MYSQL_ROOT_PASSWORD=$rootPassword `
  --from-literal=MYSQL_PASSWORD=$dbPassword `
  --from-literal=JWT_SECRET_KEY=$jwtSecret `
  --from-literal=FLASK_SECRET_KEY=$frontendSecret
$backofficeSecret = python -c "import secrets; print(secrets.token_urlsafe(32))"
@{
  apiVersion = 'v1'; kind = 'Secret'; type = 'Opaque'
  metadata = @{ name = 'backoffice-secrets'; namespace = 'ecommerce' }
  stringData = @{ BACKOFFICE_SECRET_KEY = $backofficeSecret }
} | ConvertTo-Json -Depth 5 -Compress | kubectl create -f -
```

Il secondo comando crea il Secret backoffice soltanto se non esiste già; per un'installazione esistente riutilizzalo. La procedura automatica evita di passare i valori dei segreti negli argomenti di `kubectl`.

Applica i manifest nell'ordine indicato. Non applicare `02-secret.example.yaml`: contiene esclusivamente segnaposto. Crea la ConfigMap d'inizializzazione direttamente dagli stessi script SQL usati da Compose, evitando di duplicare lo schema:

```powershell
kubectl create configmap mysql-init -n ecommerce `
  --from-file=database/init/001_schema.sql `
  --from-file=database/init/002_demo_items.sql `
  --dry-run=client -o yaml | kubectl apply -f -
```

La PVC usa lo StorageClass locale `standard`; non serve creare manualmente un PV:

```powershell
kubectl apply -f k8s/01-config.yaml
kubectl apply -f k8s/03-storage.yaml
kubectl apply -f k8s/04-mysql.yaml
kubectl -n ecommerce rollout status statefulset/mysql --timeout=180s
kubectl apply -f k8s/05-apps.yaml
kubectl apply -f k8s/09-backoffice.yaml
kubectl -n ecommerce rollout status deployment/backend --timeout=120s
kubectl -n ecommerce rollout status deployment/frontend --timeout=120s
kubectl -n ecommerce rollout status deployment/backoffice --timeout=120s
kubectl apply -f k8s/07-network-policy.yaml
kubectl -n ecommerce delete networkpolicy ecommerce-traffic backend-db-egress backoffice-ingress backend-proxy-ingress --ignore-not-found
docker compose -f docker-compose.proxy.yml up -d
```

Nel deployment manuale elimina le sole quattro policy obsolete indicate dopo aver applicato con successo il nuovo manifest. Controlla anche eventuali altre NetworkPolicy preesistenti: regole aggiuntive possono ampliare gli accessi, poiché Kubernetes le combina per unione.

Puoi creare un amministratore nel database anche in Kubernetes; il comando chiede la password senza metterla negli argomenti:

```powershell
kubectl -n ecommerce exec -it deployment/backend -- flask --app app:create_app create-admin --email admin@example.test
```

Applica l'HPA solo dopo aver installato e verificato Metrics Server:

```powershell
kubectl top nodes
kubectl apply -f k8s/08-hpa.yaml
kubectl -n ecommerce get hpa
```

Metrics Server non è incluso automaticamente in ogni cluster kind. Se `kubectl top` non funziona, installa una versione compatibile seguendo la documentazione ufficiale di Kubernetes/Metrics Server e verifica la disponibilità dell'API `metrics.k8s.io`. In un cluster demo piccolo l'HPA può non scalare per mancanza di carico o di capacità: è un esercizio di configurazione, non una garanzia di scalabilità.

Per usare il nome `ecommerce.local` invece di `localhost`, aggiungi `127.0.0.1 ecommerce.local` al file Windows `C:\Windows\System32\drivers\etc\hosts` (richiede privilegi amministrativi) e visita `http://ecommerce.local:8080`.

## Monitoraggio con Prometheus e Grafana

La directory `monitoring\` contiene la configurazione per Kubernetes su Docker Desktop:

| File | Funzione |
|---|---|
| `deploy-monitoring.ps1` | Installa o aggiorna lo stack, prepara gli account e abilita e verifica la telemetria. |
| `deploy-app-metrics.ps1` | Abilita le metriche nei tre Deployment, senza modificare le immagini. |
| `verify-monitoring.ps1` | Controlla tramite Prometheus la disponibilità delle metriche applicative, MySQL, Kubernetes e nodo. |
| `open-grafana.ps1` | Apre un port-forward Grafana esclusivamente su `127.0.0.1`. |
| `values.yaml` | Configura il chart Helm, la persistenza e l'individuazione dei ServiceMonitor. |
| `app-metrics.yaml`, `mysql-exporter.yaml` | Service, NetworkPolicy, exporter e ServiceMonitor. |
| `dashboard.yaml` | Dashboard Grafana per richieste, latenza, MySQL e stato dei target. |
| `instrumentation.py` | Strumentazione condivisa delle tre applicazioni Flask. |

### Prerequisiti e deployment

Servono Docker Desktop e il cluster avviati, `kubectl`, Helm 3, accesso Internet ai chart e alle immagini dello stack, StorageClass `standard` e privilegi Kubernetes per creare risorse e CRD a livello cluster. Le immagini applicative già distribuite devono contenere la strumentazione Prometheus e la relativa dipendenza: il monitoraggio non le costruisce né le sostituisce. Lo stack usa il chart `kube-prometheus-stack` **69.8.2**, con Prometheus Operator, kube-state-metrics, node-exporter e Grafana. Alertmanager è disabilitato: non viene configurato alcun invio di notifiche. I comandi seguenti usano il context `docker-desktop`; verifica che sia quello desiderato.

I Dockerfile delle tre app impostano `METRICS_ENABLED=true` per default e dichiarano la porta interna `9100`, senza pubblicarla sull'host; anche i manifest Kubernetes impostano esplicitamente la variabile a `true`. Per disabilitare le metriche imposta `false` nel container o nel Deployment; l'applicazione dei manifest o lo script di monitoring la reimpostano a `true`. La modifica dei Dockerfile non aggiorna immagini e Pod già esistenti: costruisci e distribuisci separatamente le nuove immagini quando necessario.

Su questa macchina Helm 3.18.6 è disponibile in `%LOCALAPPDATA%\EcommerceMonitoring\bin`; lo script di deployment aggiunge tale cartella all'inizio del PATH del processo, dando precedenza a un eventuale Helm installato lì rispetto a quello globale. Il controllo delle release in corso usa `helm list --pending`, disponibile in Helm 3 e 4; il deployment completo è stato verificato con Helm 3. L'installazione richiede risorse aggiuntive in Docker Desktop, oltre a spazio per due PVC: 10 GiB per Prometheus e 2 GiB per Grafana. Lo storage local-path non è un backup né storage replicato.

Con il deployment e-commerce e MySQL già funzionanti:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\monitoring\deploy-monitoring.ps1 -Context docker-desktop
```

Lo script:

1. Verifica context, nodi, StorageClass, Deployment e disponibilità di MySQL; crea il namespace `monitoring` se necessario.
2. Crea, se non esiste, il Secret `monitoring-grafana-admin` con utente `admin` e password casuale, e configura Grafana per usarlo. Riutilizza un Secret esistente senza sostituire le credenziali; se manca ma esistono già release Helm o PVC Grafana, si interrompe per evitare di perdere l'accesso. Prepara anche il Secret e l'account MySQL dedicato `ecommerce_metrics`@`%`, senza passare la password negli argomenti. Se l'account esiste ma manca il Secret, si interrompe invece di modificarlo. L'account viene creato senza privilegi `SELECT` sulle tabelle applicative: l'exporter raccoglie solo status e variabili globali, disabilitando i collector di replica, InnoDB e query response time attivi per default. L'account `%` è raggiungibile da host diversi se la rete lo permette: proteggi l'accesso a MySQL e verifica l'enforcement delle NetworkPolicy.
3. Installa lo stack Helm nel namespace `monitoring`, con dashboard Kubernetes e dashboard e-commerce, e aggiunge le NetworkPolicy per consentire a Prometheus la porta metriche delle app e all'exporter l'accesso a MySQL. Le policy sono additive rispetto a quelle esistenti.
4. Imposta `METRICS_ENABLED=true` nei tre Deployment e attende il rollout, mantenendo immagini e relative policy di pull invariate. Una modifica del template riavvia i Pod e può causare una breve interruzione. Non elimina né rigenera la PVC MySQL o i Secret dell'applicazione.
5. Attende e controlla le metriche via API Prometheus. Se rollout o verifica falliscono lo script termina con errore; risorse e rollout già eseguiti restano sul cluster e vanno ispezionati prima di riprovare. Se le immagini non contengono la strumentazione, la verifica delle metriche fallisce: prepara e distribuisci separatamente immagini compatibili.

Per abilitare nuovamente le metriche nelle applicazioni o eseguire solo la verifica:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\monitoring\deploy-app-metrics.ps1 -Context docker-desktop
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\monitoring\verify-monitoring.ps1 -Context docker-desktop
```

La configurazione del monitoraggio dei Deployment è applicata al cluster dallo script: dopo un successivo redeploy delle applicazioni verifica che le metriche siano ancora abilitate e, se necessario, ripeti `deploy-app-metrics.ps1`.

Per verificare l'abilitazione delle metriche e i rollout con comandi simulati, senza modificare il cluster:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\test_deploy_app_metrics.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\test_monitoring_helm_pending.ps1
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\test_monitoring_grafana_secret.ps1
```

### Accesso a Grafana e dati raccolti

In un terminale PowerShell separato, mantieni attivo il tunnel:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\monitoring\open-grafana.ps1 -Context docker-desktop
```

Apri `http://127.0.0.1:3000`. Per scegliere un'altra porta host usa `-Port 3001`. Il tunnel termina con `Ctrl+C`; non espone Grafana in LAN. L'utente iniziale è `admin`; per leggere la password iniziale dal Secret Kubernetes:

```powershell
$encoded = kubectl --context docker-desktop -n monitoring get secret monitoring-grafana-admin -o jsonpath='{.data.admin-password}'
[Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($encoded))
```

Il comando mostra la password nel terminale: non condividerla. Il Secret è creato dallo script, non è il Secret `monitoring-grafana` menzionato nelle note standard del chart Helm, che vengono nascoste perché non adatte a questa configurazione e a PowerShell. Se il deployment si interrompe prima della creazione, il Secret potrebbe non esistere. Dopo un cambio password nell'interfaccia, il Secret conserva la password iniziale e non rappresenta necessariamente quella corrente; il database Grafana è sul PVC.

Prometheus conserva i campioni per 7 giorni. Le tre app espongono su una porta interna separata `9100` contatori HTTP, durata delle richieste e metriche del processo Python; i label usano i template delle route, non URL completi o dati delle richieste. La strumentazione è pensata per il processo Flask singolo usato dalla demo, non per un server multiprocesso. MySQL exporter espone le statistiche globali sulla porta interna `9104`. Lo stack raccoglie anche metriche di oggetti e nodi Kubernetes; la disponibilità dei singoli endpoint del control plane dipende dalla configurazione kind. Non sono raccolti log, trace distribuite o metriche di business. Le metriche non sono autenticate: non pubblicare le porte degli exporter e verifica che il CNI faccia rispettare le NetworkPolicy.

Per diagnosticare un errore, controlla il rollout, i PVC, i log dell'exporter e i target Prometheus; `mysql_up` verifica la connessione al database, mentre `mysql_exporter_collector_success` mostra se i collector effettivamente funzionano:

```powershell
kubectl --context docker-desktop -n monitoring get pods,pvc,servicemonitors
kubectl --context docker-desktop -n monitoring logs deployment/ecommerce-mysql-exporter
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\monitoring\verify-monitoring.ps1 -Context docker-desktop
```

I Secret, l'account MySQL, i PVC e i componenti cluster-wide del chart non vengono eliminati dagli script di rimozione del deployment e-commerce. Non eliminare PVC o account per pulizia senza verificare prima l'impatto sui dati e sull'installazione di monitoraggio.

Se l'installazione viene interrotta o l'API server risulta instabile, verifica la salute dell'API e lo stato della release prima di riprovare:

```powershell
kubectl --context docker-desktop get --raw=/readyz
helm --kube-context docker-desktop -n monitoring history monitoring
kubectl --context docker-desktop -n monitoring get pods,pvc
```

Se Helm non è nel PATH, usa `%LOCALAPPDATA%\EcommerceMonitoring\bin\helm.exe`. La release in stato `pending-install` richiede un recupero Helm appropriato prima di ripetere il deployment; lo script si arresta in questa condizione. Non eliminare automaticamente Secret, release o PVC: la rimozione può causare perdita di dati.

**Verifica sul cluster `desktop` del 4 dicembre 2026:** Grafana, Prometheus e i PVC sono pronti; sono state verificate le metriche delle tre app, di MySQL e di tutti e quattro i nodi. Grafana ha richiesto alcuni riavvii durante le migrazioni iniziali del database locale. I namespace `ecommerce` e `monitoring` e le relative PVC sono stati ricreati su autorizzazione: il database MySQL è nuovo e l'utente amministratore del backoffice va ricreato con il comando indicato sopra.

## Storage, networking e sicurezza

- Il PVC usa lo StorageClass `standard` con provisioner local-path; i dati rimangono sul nodo assegnato e non sono replicati. La perdita/ricreazione del nodo può rendere i dati inaccessibili o cancellarli. Non equivale a storage distribuito, backup o alta disponibilità.
- Le NetworkPolicy hanno effetto solo se il CNI del cluster le implementa. Nel cluster verificato è presente kindnet: verifica l'enforcement prima di considerarle un confine di sicurezza effettivo.
- Il Secret Kubernetes è codificato in base64 nell'API, non cifrato per definizione. Proteggi RBAC, backup e accesso al cluster; per ambienti reali usa un secret manager e cifratura at-rest.
- Le immagini applicative eseguono come UID non root, rimuovono capability, impediscono privilege escalation e usano filesystem root read-only. MySQL mantiene il filesystem scrivibile per compatibilità dell'immagine, limitando i mount persistenti e temporanei.
- I servizi applicativi hanno richieste/limiti di risorse, probe, quota, LimitRange e HPA. Le risorse devono essere adattate ai limiti del computer che ospita Docker Desktop.
- Usa TLS, un server WSGI di produzione, gestione/migrazione schema dedicata, backup ripristinabili, rate limiting, logging/monitoring, gestione sicura dei segreti e revisioni delle dipendenze prima di qualunque uso oltre il laboratorio.

## Troubleshooting e pulizia Kubernetes

```powershell
kubectl -n ecommerce get all,pvc,pv,ingress,networkpolicy,hpa
kubectl -n ecommerce describe pod <pod-name>
kubectl -n ecommerce logs deployment/backend
kubectl -n ecommerce logs statefulset/mysql
kubectl -n ecommerce get events --sort-by=.lastTimestamp
```

Se il PVC resta `Pending`, controlla corrispondenza tra nome nodo, `nodeAffinity`, `storageClassName` e PV, oltre all'esistenza del percorso sul nodo kind. Se un Pod non parte, ispeziona gli eventi per immagini non caricate, Secret mancanti o limiti/quota. Se le NetworkPolicy interrompono il traffico, verifica prima il supporto del CNI e poi i selettori/porte. Per il proxy Docker verifica che il container NGINX sia collegato alla rete `kind`, che i NodePort `30080`, `30081` e `30082` siano attivi e che la subnet autorizzata nella NetworkPolicy corrisponda alla rete Docker.

Per rimuovere workload, Service, Ingress, HPA e NetworkPolicy del progetto, preservando namespace, PVC, Secret, ConfigMap, quota e LimitRange:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\undeploy-kubernetes.ps1 -Context docker-desktop
```

Lo script elimina solo le risorse applicative indicate per nome, compresi MySQL e backoffice, e attende la rimozione dei Pod. Il database persistente e le credenziali rimangono disponibili per un successivo deployment. Non ferma il container proxy Docker, che va arrestato separatamente se non serve. Ripetere lo script è consentito; in caso di errore si interrompe e la rimozione può essere parziale.

Per eliminare **tutto il namespace `ecommerce`**, inclusi eventuali oggetti non appartenenti a questa applicazione, Secret e tutte le PVC, usa invece:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\destroy-kubernetes.ps1 -Context docker-desktop -ConfirmDeletion 'DELETE ecommerce ON docker-desktop'
```

Il valore di `-ConfirmDeletion` deve essere esattamente `DELETE ecommerce ON <context>`, con il context scelto. L'operazione è distruttiva: con la reclaim policy `Delete` il provisioner può eliminare definitivamente anche i dati MySQL. Con policy `Retain` o altri provisioner, il PV e i dati possono invece rimanere: verifica separatamente PV e storage. La cancellazione del namespace non rimuove il proxy Docker né il cluster.

La rimozione del cluster può comportare perdita dei dati demo.
Se hai creato il cluster kind opzionale per questa demo e vuoi eliminarlo, usa separatamente `kind delete cluster --name ecommerce-demo`.
