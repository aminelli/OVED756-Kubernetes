# Laboratorio di ethical hacking Kubernetes

## Scopo e regole

Il laboratorio simula, in modo limitato e non distruttivo, alcune fasi di un attacco contro la demo e-commerce: accesso anonimo a risorse protette, verifica di privilegi e tentativo di movimento laterale verso MySQL. Usarlo **solo su un ambiente autorizzato**, con una finestra di test concordata. Il contesto Kubernetes selezionato e il proxy locale devono appartenere alla stessa demo; l'host può essere condiviso.

Non esegue brute force, furto di token o Secret, query ai dati applicativi, exploit, escalation, scansioni estese, modifiche alle risorse Kubernetes o cancellazioni. Le verifiche attive generano richieste HTTP, query di autorizzazione Kubernetes e fino a due connessioni TCP MySQL; possono comparire nei log e nelle metriche. Il controllo di rete avvia temporaneamente un processo Python **nei Pod applicativi esistenti** tramite `kubectl exec`, senza creare Pod o modificare file.

Prerequisiti: PowerShell, `kubectl`, context esplicito, namespace `ecommerce` e applicazioni disponibili. Il test web usa esclusivamente `127.0.0.1:8080` (porta modificabile) e richiede il proxy della demo; la verifica RBAC richiede autorizzazione a impersonare il ServiceAccount di test; la verifica di rete richiede il permesso `pods/exec` nei Pod `backend` e `frontend`, Python e DNS funzionanti. Non concedere privilegi aggiuntivi solo per nascondere un esito inconcludente.

## Esecuzione

Dalla radice del progetto, anteprima senza richieste o comandi Kubernetes:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\ethical-hacking\simulate.ps1 -Context docker-desktop
```

Solo dopo aver verificato il contesto e ottenuto l'autorizzazione, esegui le simulazioni:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\ethical-hacking\simulate.ps1 -Context docker-desktop -Execute -Authorization 'SIMULATE ecommerce ON docker-desktop'
```

Per limitare l'esecuzione a uno scenario, usa ad esempio `-Scenario rbac`; i valori disponibili sono `web`, `rbac` e `network`. Con `-ProxyPort 8081` si usa un'altra porta **solo su loopback**. La stringa di autorizzazione deve includere esattamente il context selezionato. Nessuna credenziale viene richiesta o stampata.

Esiti:

| Esito | Significato |
|---|---|
| `EXPECTED` | L'osservazione corrisponde al risultato atteso del singolo test; non certifica la sicurezza. |
| `FINDING` | Il comportamento osservato richiede analisi: ad esempio accesso anonimo o connessione inattesa. |
| `INCONCLUSIVE` | Prerequisito, permesso, rete o risposta inattesa impediscono una conclusione. |

Il codice di uscita è `0` se tutte le osservazioni sono attese, `1` se ci sono finding senza verifiche inconcludenti, `2` se almeno una verifica è inconcludente. Se sono presenti sia finding sia risultati inconcludenti, il codice è `2`: leggere sempre il riepilogo completo. Errori di avvio o autorizzazione causano un'uscita non zero.

## Scenario 1 — accesso anonimo alle API e al backoffice

**Ipotesi:** un visitatore non autenticato prova a consultare API amministrative e ordini.

1. Verifica che il proxy locale sia attivo e avvia `-Scenario web` con l'autorizzazione prevista.
2. Lo script usa `GET /api/items` come controllo positivo: deve restituire `200`, altrimenti i controlli successivi sono inconcludenti.
3. Esegue `GET /api/admin/me`, `/api/admin/users` e `/api/orders` senza cookie o Bearer token. `401` o `403` sono attesi; `200` è un finding. Altri codici non dimostrano protezione.
4. Richiede `/admin/` senza sessione: è atteso il redirect a `/admin/login`; `200` è un finding, altri esiti sono inconcludenti.
5. Se emerge un finding, confronta routing del proxy, decoratori di autorizzazione e log, senza salvare risposte contenenti dati.

**Limiti:** verifica esclusivamente accessi anonimi; non dimostra l'isolamento tra utenti autenticati, la resistenza a token alterati o l'assenza di altre vulnerabilità.

## Scenario 2 — permessi del ServiceAccount predefinito

**Ipotesi:** un workload compromesso potrebbe usare l'identità Kubernetes predefinita per leggere Secret o creare Pod e sessioni exec.

1. Esegui `-Scenario rbac` con un'identità autorizzata a effettuare la simulazione tramite impersonificazione.
2. Lo script esegue `kubectl auth can-i` come `system:serviceaccount:ecommerce:default`, nel solo namespace `ecommerce`, per `get`/`list secrets`, `create pods` e `create pods` con subresource `exec`. Non legge Secret, crea Pod o apre sessioni con quell'identità.
3. `yes` è un finding da valutare; `no` è l'esito atteso. Un errore di impersonificazione, API irraggiungibile o output inatteso è **inconcludente**, non un diniego.
4. Per analizzare un finding, esamina Role, RoleBinding e ClusterRoleBinding pertinenti e ripeti il controllo dopo una remediation approvata. Il controllo non verifica altri ServiceAccount, permessi indiretti o risorse cluster-scoped.

Il progetto include anche [audit Kubernetes](../scripts/audit-kubernetes.ps1) e una [matrice CIS](../matrice-cis-kubernetes.md). L'analisi di rbac-tool è cluster-wide: considerare l'autorizzazione e la sensibilità dei report prima di eseguirla.

## Scenario 3 — movimento laterale frontend → MySQL

**Ipotesi:** un processo nel Pod frontend tenta una connessione TCP diretta al database, che il progetto intende riservare al backend e all'exporter autorizzato.

1. Verifica che MySQL e i Deployment `backend` e `frontend` siano pronti e che il CNI possa applicare NetworkPolicy; controlla anche le policy additive del monitoraggio.
2. Esegui `-Scenario network`. Il test usa il nome `mysql.ecommerce.svc.cluster.local:3306` e una connessione TCP, senza login MySQL o invio di query.
3. Prima testa `backend → MySQL`: se fallisce o la risoluzione DNS/exec non funziona, il test frontend viene saltato e l'esito è inconcludente.
4. Se la baseline funziona, testa `frontend → MySQL`: connessione riuscita = finding rispetto all'isolamento previsto. Un timeout è compatibile con un blocco; rifiuto della connessione, errore DNS o errore exec sono inconcludenti.
5. Un timeout **non dimostra da solo** che sia la NetworkPolicy a bloccare il traffico: verificare CNI, policy effettive, endpoint, DNS, firewall e log prima di concludere.

Il test simula un processo già presente nel Pod: non dimostra che un attaccante sia in grado di ottenere accesso exec. Non modifica la policy e non testa altre sorgenti, destinazioni o porte.

## Gestione dei risultati

Annotare data, autorizzazione, context, versione Kubernetes, scenario, output, prerequisiti e limitazioni. Non includere password, token o dati applicativi nei report. Per ogni finding verificare l'impatto effettivo, assegnare una priorità, concordare una correzione e ripetere il test. Le modifiche ai controlli del cluster non sono incluse in questa simulazione.
