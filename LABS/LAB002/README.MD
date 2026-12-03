# Documentazione

## Compilazione

```sh
# Creazione immagine v1
docker build -t web_app_spring:v1.0 .
# Creazione immagine v2
docker build -t web_app_spring:v2.0 .

# Hardening
docker scout quickview maven:3.9-eclipse-temurin-21
docker scout policy maven:3.9-eclipse-temurin-21
docker scout recommendations maven:3.9-eclipse-temurin-21

docker scout quickview eclipse-temurin:21-jre-alpine

trivy image eclipse-temurin:21-jre-alpine

# Tag immagine per upload su repository centralizzato v1
docker tag web_app_spring:v1.0 aminelli/web_app_spring:v1.0
# Tag immagine per upload su repository centralizzato v2
docker tag web_app_spring:v2.0 aminelli/web_app_spring:v2.0

# Push su docker hub v1
docker push aminelli/web_app_spring:v1.0
# Push su docker hub v2
docker push aminelli/web_app_spring:v2.0

# Deployment su kubernetes
kubectl apply -f kube-deployment.yaml

# Test imagine realizzato con lancio container di prova
docker network create net-test
# Container di test da Imagine v1
docker run -d --name webapp-v1 --hostname webapp-v1 --network net-test  -p 8580:8080 web_app_spring:v1.0
# Container di test da Imagine v2
docker run -d --name webapp-v2 --hostname webapp-v2 --network net-test -p 8580:8080 web_app_spring:v2.0

# Per eliminare definitivamente il Deployment su kubernetes
kubectl delete -f kube-deployment.yaml

```


```sh
# Deploy in docker di portainer
ocker run -d -p 8900:8000 -p 9443:9443 --name portainer --restart=always -v /var/run/docker.sock:/var/run/docker.sock -v portainer_data:/data portainer/portainer-ce:latest

# Creazione Container di test agganciato alla rete bridge denominata kind 
docker run -it --name debian --network kind debian /bin/bash


# All'interno del container lanciare i comandi
apt-get update
apt-get install -y curl net-tools iputils-ping
curl -k http://desktop-worker:30080
curl -k http://desktop-worker2:30080
curl -k http://desktop-worker3:30080

```
