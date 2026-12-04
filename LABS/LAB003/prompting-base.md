Siamo in un contesto Kubernetes, container runtime, IaC, DevOps.

Voglio che tu realizzi:

- una piccola applicazione di frontend python con flask:
  - Si tratta di un e-commerce demo da realizzare
  - voglio che dietro vi sia un database mysql
- una piccola applicazione di backend demo con python con clask:
  - Si tratta del backed dell'applciazione di ecommerce
  - Prevedi utenze, login, gestioni ordini e aricoli
- Progetta le query SQL del DB
- Per i test prevedi la creazione di:
  - Container Images
  - L'uso di Docker-Compose per verificare le applicazioni 
  - Il deployment su un ambiente kubernetes

Il mio ambiente demo è un docker desktop  con un cluster kubernetes con 4 nodi implementato con kind.

Per il deployment su kubernetes prevedi:
- Creazione di POD per le app python
- Creazione di uno StatefullSet per mysql
- Creazione di ReplicaSet
- Creazione di Deployment
- Creazione di Service
- Creazione di NetworkPolicy
- Creazione di regole di ingress
- Gestione dello storage (locale sui Nodi)
- Quotas
- ConfigMap
- Secrets
- LimitRange
- HorizontalPod Autoscaler
- Hardening sulla sicurezza dei pod

Per la creazione delle immagini prevedi:
- Dockerfile
- Test con docker compose
- Hardening delle immagini
- Test di sicurezza in generale

Usa una nomenclatura inglese per il codice sorgente.

Genera una documentazione dettagliata in markdown comprensiva anche di tutti i comandi utili.

Sii preciso, tecnico, spiega bene i passaggi.

Effettua tutti i test.

Se hai bisogno di altro per aspetti che non sono riuscito a descrivere o che ho descritto male, ponimi le domande prima di iniziare a generare il tutto.