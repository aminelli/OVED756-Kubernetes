# Prompt: e-commerce demo con Flask, MySQL e Kubernetes

Agisci come un senior engineer con esperienza in Python, Flask, MySQL, Docker, Kubernetes, IaC, DevOps e sicurezza applicativa.

## Obiettivo

Progetta e realizza un'applicazione e-commerce dimostrativa composta da:

- un frontend web in Python con Flask;
- un backend API in Python con Flask;
- un database MySQL;
- gli strumenti e la documentazione necessari per eseguire i test in locale e distribuire l'applicazione su Kubernetes.

Il frontend deve comunicare con il backend tramite API HTTP. Il backend è l'unico componente applicativo autorizzato ad accedere al database.

## Ambiente di destinazione

L'ambiente demo è Docker Desktop su Windows, con un cluster Kubernetes a quattro nodi creato con kind. Prima di scegliere i dettagli operativi, verifica e documenta eventuali prerequisiti o differenze rilevanti tra Docker Desktop, kind e Kubernetes. Non dare per scontata la presenza di componenti aggiuntivi, come un Ingress Controller o Metrics Server: indica come verificarli e, se necessario, come installarli.

## Requisiti funzionali

Realizza un e-commerce dimostrativo che includa:

- registrazione e autenticazione degli utenti;
- consultazione e gestione degli articoli;
- creazione e consultazione degli ordini;
- controlli di autorizzazione appropriati per le operazioni sugli utenti e sugli ordini.

Definisci un'API coerente tra frontend e backend, documentandone gli endpoint, i payload e i principali codici di risposta. Gestisci in modo esplicito validazione degli input, errori applicativi e casi di accesso non autorizzato.

## Database

- Progetta lo schema MySQL per utenti, articoli e ordini, includendo relazioni, vincoli e indici necessari.
- Fornisci script SQL versionati o una strategia equivalente per creare e aggiornare lo schema e inizializzare dati dimostrativi.
- Usa query parametrizzate e transazioni dove opportuno.
- Documenta come vengono gestite le credenziali e la connessione al database.

## Container e test in locale

- Fornisci un Dockerfile per ciascun servizio applicativo e configura Docker Compose per avviare frontend, backend e MySQL.
- Includi health check e dipendenze/condizioni di avvio appropriate; non affidarti soltanto all'ordine di avvio dei container per garantire la disponibilità del database.
- Prevedi test automatizzati per le funzionalità principali e per le API; includi istruzioni per eseguirli.
- Applica l'hardening delle immagini: immagini base appropriate e, ove compatibile, fissate a versioni esplicite; dipendenze riproducibili; utente non privilegiato; riduzione dei componenti e dei permessi non necessari.
- Includi verifiche di sicurezza per dipendenze e immagini, indicando gli strumenti scelti, i comandi e come interpretare i risultati. Non dichiarare superati test che non sono stati realmente eseguiti.

## Deployment Kubernetes

Fornisci manifest Kubernetes (o un sistema di templating leggero, motivandone l'uso) per:

- Deployment per frontend e backend, con Pod e ReplicaSet gestiti dai Deployment;
- StatefulSet per MySQL e storage persistente tramite PersistentVolumeClaim;
- Service per la comunicazione interna e l'esposizione prevista;
- Ingress e relative istruzioni per predisporre un Ingress Controller, se non già disponibile;
- NetworkPolicy per limitare il traffico ai flussi necessari;
- ConfigMap e Secret per separare configurazione e dati sensibili;
- ResourceQuota e LimitRange;
- HorizontalPodAutoscaler per i servizi applicativi, con prerequisiti e limiti di applicabilità nell'ambiente kind;
- probe di startup, readiness e liveness, richieste e limiti di risorse;
- misure di hardening dei Pod, come utente non root, filesystem in sola lettura ove compatibile, rimozione delle capability non necessarie, seccomp e restrizioni di escalation dei privilegi.

Non creare un ReplicaSet indipendente per i servizi già gestiti da un Deployment: spiega che il Deployment ne controlla la creazione e il ciclo di vita.

Per lo storage locale sui nodi, descrivi chiaramente i limiti di una soluzione locale in un cluster kind e fornisci una configurazione compatibile con l'ambiente demo. Evidenzia che non equivale a storage altamente disponibile o adatto alla produzione e spiega i rischi di perdita dei dati.

## Documentazione e modalità di lavoro

Produci una documentazione Markdown dettagliata che includa:

- architettura e responsabilità dei componenti;
- struttura dei file del progetto;
- prerequisiti e configurazione dell'ambiente;
- istruzioni complete per build, avvio, test, deploy, verifica e pulizia;
- tutti i comandi necessari, con varianti per PowerShell quando la sintassi differisce;
- configurazione locale di hostname/DNS e accesso all'applicazione tramite Ingress;
- troubleshooting dei problemi più probabili;
- limiti della demo e differenze rispetto a un deployment di produzione.

Usa nomi, identificatori e convenzioni in inglese nel codice sorgente e nei manifest; la documentazione può essere scritta in italiano. Non inserire credenziali reali o segreti nei file versionati e non usare valori predefiniti che possano essere scambiati per credenziali sicure.

Procedi per fasi: prima presenta una breve architettura e le assunzioni, poi realizza il progetto, infine esegui i test e riporta i risultati effettivamente ottenuti. Mantieni i file coerenti tra loro e non lasciare configurazioni o comandi non verificati senza segnalarlo.

Se un requisito è ambiguo, incompatibile con l'ambiente o richiede una decisione che cambia in modo sostanziale l'architettura, poni le domande necessarie prima di iniziare l'implementazione. Per gli aspetti non specificati che non richiedono una decisione, adotta l'assunzione più semplice e sicura e documentala.
