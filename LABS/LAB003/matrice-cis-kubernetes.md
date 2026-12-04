# Matrice di copertura CIS Kubernetes

## Perimetro e criteri

Questa matrice usa come riferimento la configurazione **CIS 2.0 di kube-bench 0.17.0**, inclusa nell'installazione degli strumenti del progetto. Non è una certificazione CIS né una valutazione completa del benchmark: il mapping di questa versione di kube-bench si ferma a Kubernetes 1.35, mentre l'audit storico ha rilevato Kubernetes 1.36.1. I risultati sono quindi **indicativi**.

La matrice distingue:

- **Audit storico**: risultato del 3 dicembre 2026, prima della ricreazione dei namespace `ecommerce` e `monitoring`. Non prova lo stato attuale.
- **Presente nei manifest**: configurazione prevista dai file locali, non necessariamente applicata o effettivamente operativa nel cluster.
- **Parziale**: esistono misure o strumenti pertinenti, ma non una verifica completa del controllo.
- **Da verificare**: non esiste evidenza sufficiente, oppure il controllo richiede una valutazione manuale.

I manifest applicativi considerati sono [MySQL](k8s/04-mysql.yaml), [frontend e backend](k8s/05-apps.yaml) e [backoffice](k8s/09-backoffice.yaml), nel namespace `ecommerce`. I componenti del chart Helm nel namespace `monitoring`, i componenti di sistema e l'host Windows/Docker Desktop non sono coperti dalle affermazioni sui quattro workload. Le regole di rete di [monitoring](monitoring/app-metrics.yaml) sono additive.

## Control plane, etcd e nodi

Lo [script di audit](scripts/audit-kubernetes.ps1) esegue kube-bench nei container dei nodi kind: `master`, `etcd`, `controlplane` e `node` sul control plane; `node` sui worker. I conteggi seguenti provengono dai report storici, non sono l'esito di un nuovo audit. `P/F/W` significa rispettivamente controlli passati, falliti e warning/manuali; un pass automatico non elimina la necessità di esaminare le condizioni di applicabilità.

| Sezione CIS 2.0 | Ambito sintetico | Copertura del progetto | Esito storico P/F/W |
|---|---|---|---|
| 1.1 | File e directory del control plane | Audit kube-bench sul control plane | 18/1/2 |
| 1.2 | Parametri API server | Audit kube-bench sul control plane | 15/7/8 |
| 1.3 | Controller manager | Audit kube-bench sul control plane | 5/1/1 |
| 1.4 | Scheduler | Audit kube-bench sul control plane | 1/1/0 |
| 2 | Configurazione etcd | Audit kube-bench sul control plane | 7/0/0 |
| 3.1 | Autenticazione e accesso al control plane | Audit kube-bench; verifiche manuali | 0/0/3 |
| 3.2 | Policy di audit Kubernetes | Audit kube-bench; verifiche manuali | 0/0/2 |
| 4.1 | File e configurazione del kubelet | Audit kube-bench su quattro nodi | 6/2/2 per nodo |
| 4.2 | Parametri del kubelet | Audit kube-bench su quattro nodi | 10/0/4 per nodo |
| 4.3 | Configurazione kube-proxy | Audit kube-bench su quattro nodi | 1/0/0 per nodo |

Tra i fallimenti storici: proprietà della directory dati etcd (`1.1.12`), CA del kubelet e parametri API di profiling e audit (`1.2.5`, `1.2.15`-`1.2.19`), estensione dei token (`1.2.30`), profiling di controller manager e scheduler (`1.3.2`, `1.4.1`) e permessi di file kubelet (`4.1.1`, `4.1.9`). Le raccomandazioni vanno validate rispetto alla versione Kubernetes e all'architettura kind prima di intervenire. Il controllo nei container kind non equivale a un audit completo del sistema operativo host.

## Policy, RBAC e workload

**Il target kube-bench `policies` (sezione 5) non viene eseguito dallo script.** Le associazioni seguenti indicano misure o strumenti pertinenti, non risultati CIS pass/fail. I controlli 5 sono manuali nella configurazione di riferimento.

| ID | Tema sintetico | Copertura e limiti |
|---|---|---|
| 5.1.1 | Uso di cluster-admin | **Parziale**: rbac-tool analizza l'intero cluster; riesaminare assegnazioni e necessità effettiva. |
| 5.1.2 | Accesso ai Secret | **Parziale**: analisi RBAC cluster-wide; non è dimostrato il minimo privilegio per tutte le identità. |
| 5.1.3 | Wildcard RBAC | **Parziale**: analisi RBAC disponibile; verificare ruoli e binding effettivi. |
| 5.1.4 | Permessi di creazione Pod | **Parziale**: analisi RBAC disponibile; verificare soggetti e possibilità indirette di creare workload. |
| 5.1.5 | Utilizzo dei ServiceAccount predefiniti | **Da verificare**: i quattro manifest applicativi non specificano un ServiceAccount dedicato. |
| 5.1.6 | Montaggio dei token ServiceAccount | **Parziale**: la [policy Kyverno locale](policies/audit-workloads.yaml) lo controlla, ma i quattro manifest non impostano esplicitamente `automountServiceAccountToken: false`; l'exporter MySQL lo imposta. Verificare anche ServiceAccount e Pod effettivi. |
| 5.1.7 | Appartenenza a system:masters | **Da verificare**: esaminare autenticazione e identità del cluster; l'analisi RBAC non basta da sola. |
| 5.1.8 | Permessi bind, impersonate ed escalate | **Parziale**: rbac-tool analizza il cluster; verificare tutti i soggetti e le deleghe. |
| 5.1.9 | Creazione di PersistentVolume | **Parziale**: analisi RBAC disponibile; verificare le autorizzazioni cluster-wide. |
| 5.1.10 | Accesso al proxy dei nodi | **Parziale**: analisi RBAC disponibile; verificare i permessi sulla subresource. |
| 5.1.11 | Approvazione delle richieste di certificato | **Parziale**: analisi RBAC disponibile; verificare i permessi sulla subresource. |
| 5.1.12 | Modifica dei webhook di ammissione | **Parziale**: analisi RBAC disponibile; verificare tutti i soggetti autorizzati. |
| 5.1.13 | Creazione di token ServiceAccount | **Parziale**: analisi RBAC disponibile; verificare i permessi sulla subresource token. |
| 5.2.1 | Meccanismo attivo di controllo delle policy | **Da verificare**: Kyverno è usato solo come CLI locale; la sua policy non è installata come controllo di ammissione dal progetto. |
| 5.2.2 | Container privilegiati | **Parziale**: i quattro manifest non richiedono `privileged`; nessun enforcement di ammissione dimostrato. |
| 5.2.3 | Namespace PID dell'host | **Parziale**: i quattro manifest non richiedono `hostPID`; nessun enforcement dimostrato. |
| 5.2.4 | Namespace IPC dell'host | **Parziale**: i quattro manifest non richiedono `hostIPC`; nessun enforcement dimostrato. |
| 5.2.5 | Rete dell'host | **Parziale**: i quattro manifest non richiedono `hostNetwork`; nessun enforcement dimostrato. |
| 5.2.6 | Escalation di privilegi | **Parziale**: `allowPrivilegeEscalation: false` nei quattro manifest; Kyverno CLI lo controlla anche sugli init container, ma non impone la regola al cluster. |
| 5.2.7 | Esecuzione come root | **Parziale**: `runAsNonRoot: true` e UID non zero nei quattro manifest; Kyverno CLI verifica il requisito, non l'ammissione cluster-wide. |
| 5.2.8 | Capability NET_RAW | **Parziale**: i quattro container eliminano tutte le capability; nessun enforcement cluster-wide dimostrato. |
| 5.2.9 | Capability aggiuntive | **Parziale**: `capabilities.drop: [ALL]` nei quattro container, senza capability aggiunte; nessun enforcement cluster-wide dimostrato. |
| 5.2.10 | Container Windows HostProcess | **Da verificare**: i manifest applicativi sono per container Linux; nessuna policy di ammissione generale è dimostrata. |
| 5.2.11 | Volumi hostPath | **Parziale**: i quattro manifest non dichiarano volumi hostPath; lo storage local-path e altri workload richiedono verifica separata. |
| 5.2.12 | Porte host dei container | **Parziale**: i quattro manifest non dichiarano `hostPort`; usano Service NodePort, che sono un meccanismo diverso e vanno comunque valutati. |
| 5.3.1 | Supporto NetworkPolicy del CNI | **Da verificare**: la presenza delle [policy](k8s/07-network-policy.yaml) non dimostra che il CNI le applichi. Testare i flussi consentiti e negati. |
| 5.3.2 | NetworkPolicy nei namespace | **Parziale**: `ecommerce` ha default-deny ingresso/uscita e regole per ruolo; il monitoraggio aggiunge eccezioni. Non è dimostrata copertura di tutti i namespace. |
| 5.4.1 | Esposizione dei Secret ai container | **Parziale**: i workload applicativi usano anche variabili d'ambiente da Secret; l'exporter MySQL monta un Secret come file. Valutare accessi, runtime e alternative. |
| 5.4.2 | Gestione esterna dei Secret | **Da verificare**: il progetto crea Secret Kubernetes; non configura un gestore esterno. |
| 5.5.1 | Provenienza delle immagini tramite admission | **Da verificare**: [scan-images.ps1](scripts/scan-images.ps1) esegue scansioni locali, non verifica né impone provenienza o firme mediante ImagePolicyWebhook. |
| 5.6.1 | Separazione tramite namespace | **Parziale**: `ecommerce` e `monitoring` sono separati; verificare isolamento, RBAC e policy anche negli altri namespace. |
| 5.6.2 | Profilo seccomp | **Parziale**: `RuntimeDefault` nei quattro manifest applicativi e nell'exporter MySQL; verificare runtime e altri workload. |
| 5.6.3 | SecurityContext | **Parziale**: i quattro workload definiscono esecuzione non root, seccomp e restrizioni di privilegi e capability. Le tre app hanno root filesystem in sola lettura; MySQL non lo imposta. |
| 5.6.4 | Uso del namespace default | **Parziale**: i manifest applicativi indicano `ecommerce`; verificare le risorse effettive e gli altri componenti nell'intero cluster. |

## Strumenti ed evidenze

- [audit-kubernetes.ps1](scripts/audit-kubernetes.ps1) usa kube-bench, Kubescape, KubeLinter, Polaris, kube-score, Kyverno CLI, kubeaudit e rbac-tool. Solo kube-bench applica esplicitamente la configurazione CIS 2.0 di riferimento; gli altri hanno controlli e perimetri propri, non una corrispondenza automatica uno-a-uno.
- L'audit dei manifest riguarda `k8s`, non tutto ciò che è installato da Helm; kubeaudit riguarda il namespace live `ecommerce`, mentre rbac-tool è cluster-wide. La scansione delle immagini è separata dall'audit Kubernetes.
- L'audit storico ha segnalato anche rilievi negli strumenti statici e RBAC, tra cui il filesystem root di MySQL e l'assenza del flag esplicito di automount nei quattro workload. Polaris non ha segnalato rilievi alla soglia `danger`; ciò non significa assenza di altri rilievi.
- I [report storici](reports/kubernetes-audit/20261203-221046-a5451099557a43b6aad2dbd56112e2d3/) sono copiati nel progetto: `summary.json` e `kube-bench-<nodo>.json` riportano i dettagli. La copia è identica all'originale: i percorsi assoluti nel riepilogo indicano ancora la directory originale, mentre i file corrispondenti sono nella cartella della copia. I report possono contenere informazioni sul cluster, anche di altri namespace.
- Per aggiornare l'evidenza, eseguire l'audit descritto nel [README](README.md#audit-di-hardening-kubernetes), riesaminare i controlli manuali e la sezione `policies`, includere monitoring e altri namespace nel perimetro desiderato e usare un benchmark verificato per la versione Kubernetes effettiva. Nessuna remediation viene applicata automaticamente.
