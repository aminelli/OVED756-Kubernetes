# Documentazione

## Compilazione

```sh
# Creazione immagine
docker build -t web_app_spring:v1.0 .

# Hardening
docker scout quickview maven:3.9-eclipse-temurin-21
docker scout policy maven:3.9-eclipse-temurin-21
docker scout recommendations maven:3.9-eclipse-temurin-21

docker scout quickview eclipse-temurin:21-jre-alpine

trivy image eclipse-temurin:21-jre-alpine

# Tag immagine per upload su repository centralizzato
docker tag web_app_spring:v1.0 aminelli/web_app_spring:v1.0

# Push su docker hub
docker push aminelli/web_app_spring:v1.0


```